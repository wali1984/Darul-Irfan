import Foundation
import UserNotifications

// The check-ins and words of appreciation, planned for real: this file reads
// the person's marks, asks `EncouragementPlan` what is due, finds each
// notice's ayah, and keeps the system's pending notices in step. The rules
// themselves, and why they are as they are, are in EncouragementNotices.swift.
//
// Everything here is local to the phone: local notifications, the tracker's
// own record, My Day's own file. Nothing is sent anywhere.

// MARK: - A notice as the system takes it

/// One notice, ready to hand over.
struct EncouragementPosting: Sendable, Equatable {
    var identifier: String
    var title: String
    var subtitle = ""
    var body: String
    var category: String?
    var info: [String: String]
    var sound: Bool
    var fireDate: Date
}

/// A button of a notice.
struct EncouragementButton: Sendable, Equatable {
    var identifier: String
    var title: String
    /// Opens the app, where the others answer from the notice itself.
    var opensApp = false
}

/// A set of buttons, by the name a notice asks for it with.
struct EncouragementButtons: Sendable, Equatable {
    var category: String
    var buttons: [EncouragementButton]
}

/// The names shared by the notices and the code that answers their buttons,
/// and the few calls made on the system's notification centre. Not tied to
/// the main actor: the system's own types stay inside these functions.
enum EncouragementPost {
    enum Category {
        static let prayer = "encouragement.prayer"
        static let zikrBoth = "encouragement.zikr.both"
        static let zikrOnline = "encouragement.zikr.online"
        static let zikrPersonal = "encouragement.zikr.personal"
        static let ayah = "encouragement.ayah"
        /// The next morning's reminder about prayers, while one has no mark.
        static let makeUp = "encouragement.makeup"
    }

    enum Action {
        static let prayed = "encouragement.prayed"
        static let jamaat = "encouragement.jamaat"
        static let qaza = "encouragement.qaza"
        static let pause = "encouragement.pause"
        static let zikrOnline = "encouragement.zikr.online"
        static let zikrPersonal = "encouragement.zikr.personal"
        static let zikrStart = "encouragement.zikr.start"
        static let openAyah = "encouragement.open-ayah"
        /// The next morning's reminder: marks each of its prayers that still
        /// has no mark.
        static let makeUpPrayed = "encouragement.makeup.prayed"
        static let makeUpQaza = "encouragement.makeup.qaza"
        static let all: Set<String> = [
            prayed, jamaat, qaza, pause, zikrOnline, zikrPersonal, zikrStart, openAyah, makeUpPrayed, makeUpQaza,
        ]
    }

    enum Info {
        /// Marks a notice as one of these: "prayer", "zikr", "makeup" or
        /// "word".
        static let kind = "encouragement"
        static let prayer = "prayer"
        /// The next morning's reminder: its prayers with no mark, as
        /// "maghrib,isha".
        static let prayers = "prayers"
        static let day = "day"
        /// Where the app shows the notice's ayah in full ("quran/2/238").
        static let ayah = "ayah"
        /// What the notice was written from: a pending one whose stamp no
        /// longer matches is written again.
        static let stamp = "stamp"
        /// Where a plain tap leads, as on every notice of the app.
        static let path = "path"
    }

    /// The notices stack together in Notification Centre.
    static let thread = "encouragement"
    /// The notice Settings sends on request; outside the plan, so a refresh
    /// leaves it alone.
    static let sampleIdentifier = "encouragement-sample"

    static func isPlanned(_ identifier: String) -> Bool {
        EncouragementRules.isCheckIn(identifier) || EncouragementRules.isAppreciation(identifier)
    }

    /// The planned notices still waiting, each with the stamp it was written
    /// with.
    static func pending() async -> [String: String] {
        let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
        var found: [String: String] = [:]
        for request in requests where isPlanned(request.identifier) {
            found[request.identifier] = request.content.userInfo[Info.stamp] as? String ?? ""
        }
        return found
    }

    /// The planned notices that have come and still stand in Notification
    /// Centre.
    static func delivered() async -> [String] {
        let notifications = await UNUserNotificationCenter.current().deliveredNotifications()
        return notifications.map { $0.request.identifier }.filter(isPlanned)
    }

    static func remove(pending identifiers: [String]) {
        guard !identifiers.isEmpty else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    static func remove(delivered identifiers: [String]) {
        guard !identifiers.isEmpty else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    static func add(_ posting: EncouragementPosting, now: Date = Date()) async {
        let content = UNMutableNotificationContent()
        content.title = posting.title
        content.subtitle = posting.subtitle
        content.body = posting.body
        content.sound = posting.sound ? .default : nil
        content.threadIdentifier = thread
        if let category = posting.category { content.categoryIdentifier = category }
        content.userInfo = posting.info
        // A calendar trigger keeps to the minute, so anything due within
        // the minute would fall in the past: those go by interval.
        let interval = posting.fireDate.timeIntervalSince(now)
        let trigger: UNNotificationTrigger
        if interval < 60 {
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, interval), repeats: false)
        } else {
            trigger = UNCalendarNotificationTrigger(
                dateMatching: PrayerNotificationPlan.triggerComponents(for: posting.fireDate, timeZone: .current),
                repeats: false
            )
        }
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: posting.identifier, content: content, trigger: trigger)
        )
    }

    /// Tells the system the buttons, in the language in force. Any other
    /// set of buttons the app has registered is kept.
    static func register(_ sets: [EncouragementButtons]) async {
        let center = UNUserNotificationCenter.current()
        let ours = Set(sets.map(\.category))
        var categories = await center.notificationCategories().filter { !ours.contains($0.identifier) }
        for set in sets {
            let actions = set.buttons.map { button in
                UNNotificationAction(
                    identifier: button.identifier,
                    title: button.title,
                    options: button.opensApp ? [.foreground] : []
                )
            }
            categories.insert(UNNotificationCategory(
                identifier: set.category, actions: actions, intentIdentifiers: [], options: []
            ))
        }
        center.setNotificationCategories(categories)
    }
}

// MARK: - A button's answer

/// What a tap on a button of one of these notices asked for, read out of the
/// system's answer at once. A plain tap on the notice is not one of these:
/// it opens the page its path names, as a tap on any notice does.
struct EncouragementAnswer: Sendable, Equatable {
    var action: String
    var prayer: Prayer?
    /// The next morning's reminder: its prayers with no mark.
    var prayers: [Prayer] = []
    var dayKey: String?
    var ayahPath: String?

    init?(action: String, userInfo: [AnyHashable: Any]) {
        guard userInfo[EncouragementPost.Info.kind] != nil, EncouragementPost.Action.all.contains(action) else {
            return nil
        }
        self.action = action
        prayer = (userInfo[EncouragementPost.Info.prayer] as? String).flatMap(Prayer.init(rawValue:))
        prayers = ((userInfo[EncouragementPost.Info.prayers] as? String) ?? "")
            .split(separator: ",")
            .compactMap { Prayer(rawValue: String($0)) }
            .filter(\.isObligatory)
        dayKey = userInfo[EncouragementPost.Info.day] as? String
        ayahPath = userInfo[EncouragementPost.Info.ayah] as? String
    }

    /// The mark a prayer button gives. "I prayed" never takes a
    /// congregation mark down. The next morning's buttons mark only a
    /// prayer that still has no mark: one given since is the person's own.
    static func completion(for action: String, existing: PrayerCompletion?) -> PrayerCompletion? {
        switch action {
        case EncouragementPost.Action.prayed: return existing == .jamaat ? .jamaat : .prayed
        case EncouragementPost.Action.jamaat: return .jamaat
        case EncouragementPost.Action.qaza: return .qaza
        case EncouragementPost.Action.makeUpPrayed: return EncouragementRules.isAnswered(existing) ? nil : .prayed
        case EncouragementPost.Action.makeUpQaza: return EncouragementRules.isAnswered(existing) ? nil : .qaza
        default: return nil
        }
    }
}

// MARK: - The wording

enum EncouragementWording {
    static func question(for prayer: Prayer) -> String {
        switch prayer {
        case .fajr: return String(localized: "Have you prayed Fajr?")
        case .dhuhr: return String(localized: "Have you prayed Dhuhr?")
        case .asr: return String(localized: "Have you prayed Asr?")
        case .maghrib: return String(localized: "Have you prayed Maghrib?")
        case .isha: return String(localized: "Have you prayed Isha?")
        case .sunrise: return ""
        }
    }

    /// When the prayer's time ends, as a plain fact: the question is asked
    /// while there is still time, and this says how much.
    static func untilLine(for prayer: Prayer, time: String) -> String {
        switch prayer {
        case .fajr: return String(localized: "Sunrise is at \(time)")
        case .dhuhr: return String(localized: "Asr begins at \(time)")
        case .asr: return String(localized: "Maghrib begins at \(time)")
        case .maghrib: return String(localized: "Isha begins at \(time)")
        case .isha, .sunrise: return ""
        }
    }

    /// A notice's first line. The system shows it on one line and cuts what
    /// does not fit, so it is kept short: a question, what the next morning's
    /// reminder is about, or "MashaAllah".
    static func title(for kind: EncouragementNoticeKind) -> String {
        switch kind {
        case .prayerCheckIn(let prayer, _):
            return question(for: prayer)
        case .zikrCheckIn:
            return String(localized: "Have you done your Zikr today?")
        case .prayersToMakeUp(_, let prayers, _):
            if prayers.count >= Prayer.obligatory.count { return String(localized: "Yesterday's prayers") }
            return String(localized: "Yesterday's \(list(prayers.map(name(of:))))")
        case .zikrToMakeUp:
            return String(localized: "Yesterday's Zikr")
        case .done, .run:
            return String(localized: "MashaAllah")
        }
    }

    /// A prayer's name in the reader's language.
    static func name(of prayer: Prayer) -> String {
        String(localized: String.LocalizationValue(prayer.englishName))
    }

    /// "Asr", "Asr and Isha", "Dhuhr, Asr and Isha": the same on every
    /// platform, so not the system's own way of listing.
    static func list(_ names: [String]) -> String {
        guard var text = names.first else { return "" }
        for (index, name) in names.enumerated().dropFirst() {
            text = index == names.count - 1
                ? String(localized: "\(text) and \(name)")
                : String(localized: "\(text), \(name)")
        }
        return text
    }

    /// Under the next morning's reminder: that the day ahead is the time to
    /// make up. A prayer with no mark may have been prayed, so then it says
    /// "if"; one marked Qaza the person has said is to be made up.
    static func makeUpLine(for kind: EncouragementNoticeKind) -> String? {
        switch kind {
        case .prayersToMakeUp(_, let prayers, let unmarked):
            switch (prayers.count > 1, unmarked.isEmpty) {
            case (false, true): return String(localized: "We can make it up today.")
            case (true, true): return String(localized: "We can make them up today.")
            case (false, false): return String(localized: "If it was missed, we can make it up today.")
            case (true, false): return String(localized: "If they were missed, we can make them up today.")
            }
        case .zikrToMakeUp:
            return String(localized: "If it was missed, we can do it today.")
        default:
            return nil
        }
    }

    /// What a word of appreciation is for, under "MashaAllah"; nil for a
    /// check-in. Numbers are set in Western digits, as everywhere in the app.
    static func occasion(for kind: EncouragementNoticeKind) -> String? {
        let digits = LanguageManager.locale(for: LanguageManager.current)
        switch kind {
        case .prayerCheckIn, .zikrCheckIn, .prayersToMakeUp, .zikrToMakeUp:
            return nil
        case .done(let practice, _):
            switch practice {
            case .prayers: return String(localized: "All five prayers today.")
            case .zikr: return String(localized: "Today's Zikr is done.")
            case .practices: return String(localized: "Every practice on your list today.")
            }
        case .run(let practice, let days, _):
            switch practice {
            case .prayers: return String(localized: "\(days) days of consistent prayer.", locale: digits)
            case .zikr: return String(localized: "\(days) days of consistent Zikr.", locale: digits)
            case .practices: return String(localized: "\(days) days with every practice done.", locale: digits)
            }
        }
    }

    /// The sets of buttons, in the language in force.
    static func buttons() -> [EncouragementButtons] {
        let online = EncouragementButton(
            identifier: EncouragementPost.Action.zikrOnline, title: String(localized: "Online Zikr")
        )
        let personal = EncouragementButton(
            identifier: EncouragementPost.Action.zikrPersonal, title: String(localized: "Personal Zikr")
        )
        let start = EncouragementButton(
            identifier: EncouragementPost.Action.zikrStart, title: String(localized: "Start Zikr now"), opensApp: true
        )
        return [
            EncouragementButtons(category: EncouragementPost.Category.prayer, buttons: [
                EncouragementButton(identifier: EncouragementPost.Action.prayed, title: String(localized: "I prayed")),
                EncouragementButton(identifier: EncouragementPost.Action.jamaat, title: String(localized: "In congregation")),
                EncouragementButton(identifier: EncouragementPost.Action.qaza, title: String(localized: "Qaza, to make up")),
                EncouragementButton(identifier: EncouragementPost.Action.pause, title: String(localized: "Pause check-ins"))
            ]),
            EncouragementButtons(category: EncouragementPost.Category.zikrBoth, buttons: [online, personal, start]),
            EncouragementButtons(category: EncouragementPost.Category.zikrOnline, buttons: [online, start]),
            EncouragementButtons(category: EncouragementPost.Category.zikrPersonal, buttons: [personal, start]),
            EncouragementButtons(category: EncouragementPost.Category.ayah, buttons: [
                EncouragementButton(
                    identifier: EncouragementPost.Action.openAyah, title: String(localized: "Open in the Quran"), opensApp: true
                )
            ]),
            EncouragementButtons(category: EncouragementPost.Category.makeUp, buttons: [
                EncouragementButton(identifier: EncouragementPost.Action.makeUpPrayed, title: String(localized: "Mark as prayed")),
                EncouragementButton(identifier: EncouragementPost.Action.makeUpQaza, title: String(localized: "Mark as Qaza"))
            ])
        ]
    }
}

// MARK: - Writing a notice

enum EncouragementWriter {
    /// The set of buttons a notice asks for; nil for a word of appreciation
    /// whose quotation the app cannot open at an ayah.
    static func category(for kind: EncouragementNoticeKind, quote: EncouragementQuote?) -> String? {
        switch kind {
        case .prayerCheckIn:
            return EncouragementPost.Category.prayer
        case .zikrCheckIn(_, let online, let personal), .zikrToMakeUp(_, let online, let personal):
            if online && personal { return EncouragementPost.Category.zikrBoth }
            return online ? EncouragementPost.Category.zikrOnline : EncouragementPost.Category.zikrPersonal
        case .prayersToMakeUp(_, _, let unmarked):
            // Prayers all marked Qaza have nothing left to mark.
            return unmarked.isEmpty ? nil : EncouragementPost.Category.makeUp
        case .done, .run:
            return quote?.path == nil ? nil : EncouragementPost.Category.ayah
        }
    }

    /// What a pending check-in was written from. It changes with the
    /// notice's minute, the language, the pools and the buttons, and with
    /// the prayers a next-day reminder names; a pending notice whose stamp
    /// has changed is written again.
    static func stamp(_ notice: EncouragementNotice, language: String, revision: Int) -> String {
        let minute = Int(notice.fireDate.timeIntervalSince1970 / 60)
        var buttons = ""
        switch notice.kind {
        case .zikrCheckIn(_, let online, let personal), .zikrToMakeUp(_, let online, let personal):
            buttons = (online ? "o" : "") + (personal ? "p" : "")
        case .prayersToMakeUp(_, let prayers, let unmarked):
            buttons = prayers.map(\.rawValue).joined(separator: ",") + "/" + unmarked.map(\.rawValue).joined(separator: ",")
        default:
            break
        }
        return "\(minute)|\(language)|\(revision)|\(buttons)"
    }

    /// Where a plain tap on the notice leads.
    static func path(for kind: EncouragementNoticeKind) -> String {
        switch kind {
        case .prayerCheckIn, .prayersToMakeUp, .done(.prayers, _), .run(.prayers, _, _),
             .done(.practices, _), .run(.practices, _, _):
            return "today"
        case .zikrCheckIn, .zikrToMakeUp, .done(.zikr, _), .run(.zikr, _, _):
            return "zikr"
        }
    }

    /// The notice as the system takes it. `untilText` is the clock time the
    /// prayer's time ends at, already set in the reader's language.
    static func posting(
        for notice: EncouragementNotice,
        identifier: String? = nil,
        quote: EncouragementQuote?,
        stamp: String,
        untilText: String?
    ) -> EncouragementPosting {
        var info: [String: String] = [
            EncouragementPost.Info.stamp: stamp,
            EncouragementPost.Info.path: path(for: notice.kind)
        ]
        // Under the first line: when the prayer's time ends, or what the
        // word of appreciation is for.
        var subtitle = EncouragementWording.occasion(for: notice.kind) ?? ""
        switch notice.kind {
        case .prayerCheckIn(let prayer, let dayKey):
            info[EncouragementPost.Info.kind] = "prayer"
            info[EncouragementPost.Info.prayer] = prayer.rawValue
            info[EncouragementPost.Info.day] = dayKey
            if let untilText {
                subtitle = EncouragementWording.untilLine(for: prayer, time: untilText)
            }
        case .zikrCheckIn(let dayKey, _, _):
            info[EncouragementPost.Info.kind] = "zikr"
            info[EncouragementPost.Info.day] = dayKey
        case .prayersToMakeUp(let dayKey, _, let unmarked):
            info[EncouragementPost.Info.kind] = "makeup"
            info[EncouragementPost.Info.day] = dayKey
            if !unmarked.isEmpty {
                info[EncouragementPost.Info.prayers] = unmarked.map(\.rawValue).joined(separator: ",")
            }
            subtitle = EncouragementWording.makeUpLine(for: notice.kind) ?? ""
        case .zikrToMakeUp(let dayKey, _, _):
            // Its buttons are the Zikr check-in's, and mark that day.
            info[EncouragementPost.Info.kind] = "zikr"
            info[EncouragementPost.Info.day] = dayKey
            subtitle = EncouragementWording.makeUpLine(for: notice.kind) ?? ""
        case .done(_, let dayKey), .run(_, _, let dayKey):
            info[EncouragementPost.Info.kind] = "word"
            info[EncouragementPost.Info.day] = dayKey
        }
        if let ayah = quote?.path { info[EncouragementPost.Info.ayah] = ayah }
        return EncouragementPosting(
            identifier: identifier ?? notice.identifier,
            title: EncouragementWording.title(for: notice.kind),
            subtitle: subtitle,
            body: EncouragementQuotes.body(quote),
            category: category(for: notice.kind, quote: quote),
            info: info,
            sound: !notice.quiet,
            fireDate: notice.fireDate
        )
    }

    /// The delivered check-ins to take out of Notification Centre: those
    /// already answered, and those of a day before yesterday. A next-day
    /// reminder about prayers is answered once all five are prayed: one
    /// marked Qaza is still to be made up.
    static func answered(
        delivered: [String],
        yesterdayKey: String,
        prayerMarks: [String: [Prayer: PrayerCompletion]],
        practiceMarks: [String: Set<String>]
    ) -> [String] {
        delivered.filter { identifier in
            guard EncouragementRules.isCheckIn(identifier) else { return false }
            let parts = identifier.split(separator: "|").map(String.init)
            guard parts.count >= 3 else { return false }
            let day = parts[2]
            if day < yesterdayKey { return true }
            if parts[1] == "prayer", parts.count == 4, let prayer = Prayer(rawValue: parts[3]) {
                return EncouragementRules.isAnswered(prayerMarks[day]?[prayer])
            }
            if parts[1] == "zikr" || parts[1] == EncouragementRules.zikrToMakeUp {
                return EncouragementPlan.zikrDone(marks: practiceMarks[day])
            }
            if parts[1] == EncouragementRules.prayersToMakeUp { return EncouragementRules.isComplete(prayerMarks[day]) }
            return false
        }
    }
}

extension AppSettings {
    /// The place prayer times are worked out for: the chosen city, else the
    /// last one the phone found (`AppState.activePlace`).
    var placeInUse: PlaceCoordinate? {
        switch locationMode {
        case .manual: return manualPlace ?? lastKnownPlace
        case .device: return lastKnownPlace
        }
    }
}

// MARK: - The centre

@MainActor
final class EncouragementCenter {
    static let shared = EncouragementCenter()

    private enum Stored {
        /// The day prayer check-ins were first on: they come for the first
        /// days even before any prayer is marked.
        static let prayerSince = "encouragement.prayerSince"
        static let zikrSince = "encouragement.zikrSince"
        /// When "Pause check-ins" was pressed; they start again with the
        /// next prayer marked.
        static let prayerPausedAt = "encouragement.prayerPausedAt"
        /// The words of appreciation said, by identifier, with when.
        static let said = "encouragement.said"
        /// Of those, the ones a refresh without a mark only noted, with when.
        static let noted = "encouragement.noted"
    }

    private let defaults = UserDefaults.standard
    /// The refresh or answer running now; the next waits for it, so two
    /// never read and write the pending notices side by side.
    private var last: Task<Void, Never>?

    private func inTurn(_ work: @escaping @MainActor () async -> Void) async {
        let previous = last
        let task = Task { @MainActor in
            _ = await previous?.value
            await work()
        }
        last = task
        await task.value
    }

    // MARK: Refresh

    /// Brings the pending notices in step with the marks. `marked` is true
    /// when a mark has just been written: only then is a word of
    /// appreciation said, so opening the app never brings one hours late.
    func refresh(
        dependencies: AppDependencies,
        settings: AppSettings,
        schedules: [PrayerDaySchedule],
        marked: Bool,
        now: Date = Date()
    ) async {
        // Only over the live scheduler: a test's stand-in has no
        // notification centre behind it.
        guard dependencies.notifications is NotificationScheduler else { return }
        await inTurn {
            await self.perform(dependencies: dependencies, settings: settings, schedules: schedules, marked: marked, now: now)
        }
    }

    /// The same, working out the prayer times itself: after a mark, and
    /// after a notice's button, when no schedule is at hand.
    func refresh(dependencies: AppDependencies, settings: AppSettings, marked: Bool, now: Date = Date()) async {
        await refresh(
            dependencies: dependencies,
            settings: settings,
            schedules: Self.schedules(dependencies: dependencies, settings: settings, now: now),
            marked: marked,
            now: now
        )
    }

    static func schedules(dependencies: AppDependencies, settings: AppSettings, now: Date) -> [PrayerDaySchedule] {
        guard let place = settings.placeInUse else { return [] }
        return dependencies.prayerCalculation.schedules(
            forDaysStarting: now.addingTimeInterval(-86_400),
            days: 4,
            at: place,
            preferences: settings.calculation
        )
    }

    private func perform(
        dependencies: AppDependencies,
        settings: AppSettings,
        schedules: [PrayerDaySchedule],
        marked: Bool,
        now: Date
    ) async {
        let preferences = settings.encouragement
        let pending = await EncouragementPost.pending()
        let allowed = await dependencies.notifications.notificationsAllowed()
        guard settings.hasCompletedOnboarding, allowed else {
            EncouragementPost.remove(pending: Array(pending.keys))
            return
        }
        await EncouragementPost.register(EncouragementWording.buttons())

        // The tracker and My Day key their days by the phone's own clock.
        let zone = TimeZone.current
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let recent = DayKey.trailing(EncouragementRules.prayerKeptDays, endingAt: now, timeZone: zone)
        guard let todayKey = recent.last else { return }
        let yesterdayKey = recent.count > 1 ? recent[recent.count - 2] : todayKey
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
        let tomorrowKey = DayKey.make(from: tomorrow, timeZone: zone)

        // The prayers' marks of the days in question. While they cannot be
        // read nothing can be planned rightly, and all is left as it stands.
        guard let entries = try? await dependencies.trackerRepository.prayerLog(dayKeys: recent + [tomorrowKey]) else {
            return
        }
        var prayerMarks: [String: [Prayer: PrayerCompletion]] = [:]
        var lastMarkedAt: Date?
        for entry in entries {
            prayerMarks[entry.dayKey, default: [:]][entry.prayer] = entry.completion
            if EncouragementRules.isAnswered(entry.completion) {
                lastMarkedAt = max(lastMarkedAt ?? entry.updatedAt, entry.updatedAt)
            }
        }

        // The practices' marks. While My Day's file cannot be read (before
        // the first unlock after a restart), nothing new is asked or said
        // about them, and what is already waiting is left as it is.
        let store = MyDayStore.shared
        store.loadIfNeeded()
        let practicesReadable = store.canRead
        let listed: Set<String> = practicesReadable ? Set(store.practices.map(\.id)) : []
        var practiceMarks: [String: Set<String>] = [:]
        if practicesReadable {
            // A mark given to a practice since taken off the list is kept,
            // not counted (as Self-accountability itself counts).
            practiceMarks = store.document.practiceMarks.mapValues { $0.intersection(listed) }
        }

        var planned: [EncouragementNotice] = []
        // "Pause check-ins" stops the next morning's reminders about prayers
        // as well (the days a woman does not pray).
        var paused = false

        if preferences.prayerCheckIns {
            if defaults.string(forKey: Stored.prayerSince) == nil { defaults.set(todayKey, forKey: Stored.prayerSince) }
            if let pausedAt = defaults.object(forKey: Stored.prayerPausedAt) as? Date {
                if let lastMarkedAt, lastMarkedAt > pausedAt {
                    defaults.removeObject(forKey: Stored.prayerPausedAt)
                } else {
                    paused = true
                }
            }
            let kept = EncouragementPlan.recordKept(
                window: Array(recent.reversed()), since: defaults.string(forKey: Stored.prayerSince)
            ) { day in
                Prayer.obligatory.contains { EncouragementRules.isAnswered(prayerMarks[day]?[$0]) }
            }
            if kept, !paused {
                planned += EncouragementPlan.prayerCheckIns(
                    schedules: schedules, marks: prayerMarks, days: [todayKey, tomorrowKey], now: now, keyZone: zone
                )
            }
        } else {
            // Switched on again later, they start afresh.
            defaults.removeObject(forKey: Stored.prayerSince)
            defaults.removeObject(forKey: Stored.prayerPausedAt)
        }

        if preferences.zikrCheckIn {
            if practicesReadable {
                if defaults.string(forKey: Stored.zikrSince) == nil { defaults.set(todayKey, forKey: Stored.zikrSince) }
                let week = DayKey.trailing(EncouragementRules.zikrKeptDays, endingAt: now, timeZone: zone)
                let kept = EncouragementPlan.recordKept(
                    window: Array(week.reversed()), since: defaults.string(forKey: Stored.zikrSince)
                ) { day in
                    EncouragementPlan.zikrDone(marks: practiceMarks[day])
                }
                if kept {
                    planned += EncouragementPlan.zikrCheckIns(
                        days: [now, tomorrow],
                        listed: listed,
                        practiceMarks: practiceMarks,
                        dailyZikrEnds: Self.dailyZikrEnds(now: now, calculator: dependencies.prayerCalculation),
                        timeZone: zone,
                        now: now
                    )
                }
            }
        } else {
            defaults.removeObject(forKey: Stored.zikrSince)
        }

        // The next morning's reminders: about yesterday (this morning, if
        // still ahead) and about today (tomorrow morning). Each part comes
        // only while its check-in is on.
        if preferences.makeUp {
            let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now.addingTimeInterval(-86_400)
            if preferences.prayerCheckIns, !paused {
                let dayBeforeKey = recent.count > 2 ? recent[recent.count - 3] : yesterdayKey
                for (dayKey, before) in [(yesterdayKey, dayBeforeKey), (todayKey, yesterdayKey)] {
                    if let notice = EncouragementPlan.prayersToMakeUp(
                        dayKey: dayKey, marks: prayerMarks[dayKey], dayBefore: prayerMarks[before], timeZone: zone, now: now
                    ) {
                        planned.append(notice)
                    }
                }
            }
            if preferences.zikrCheckIn, practicesReadable {
                for day in [yesterday, now] {
                    if let notice = EncouragementPlan.zikrToMakeUp(
                        dayKey: DayKey.make(from: day, timeZone: zone),
                        week: DayKey.trailing(EncouragementRules.zikrKeptDays, endingAt: day, timeZone: zone),
                        listed: listed,
                        practiceMarks: practiceMarks,
                        timeZone: zone,
                        now: now
                    ) {
                        planned.append(notice)
                    }
                }
            }
        }

        // The pending check-ins: one still as planned stays, the rest go,
        // and what is missing is written.
        let language = settings.language.contentLanguageCode
        let urdu = language == "ur"
        let revision = ContentPoolsLibrary.shared.document.revision
        let resolver = EncouragementQuoteResolver(
            quranRepository: dependencies.quranRepository, hadithRepository: dependencies.hadithRepository
        )
        var missing: [(notice: EncouragementNotice, stamp: String)] = []
        var wanted: [String: String] = [:]
        for notice in planned {
            let stamp = EncouragementWriter.stamp(notice, language: language, revision: revision)
            wanted[notice.identifier] = stamp
            if pending[notice.identifier] != stamp { missing.append((notice, stamp)) }
        }
        // (One planned anew is written over the old one of its name.)
        let zikrUnknown = preferences.zikrCheckIn && !practicesReadable
        EncouragementPost.remove(pending: pending.keys.filter { identifier in
            guard EncouragementRules.isCheckIn(identifier), wanted[identifier] == nil else { return false }
            // While My Day's file cannot be read, what waits about the Zikr
            // is left as it is.
            if zikrUnknown, EncouragementRules.isZikrCheckIn(identifier) { return false }
            if zikrUnknown, preferences.makeUp, EncouragementRules.isZikrToMakeUp(identifier) { return false }
            return true
        })
        for item in missing.sorted(by: { $0.notice.fireDate < $1.notice.fireDate }) {
            let quote = await words(for: item.notice.kind, turn: item.notice.turn, urdu: urdu, resolver: resolver)
            await EncouragementPost.add(EncouragementWriter.posting(
                for: item.notice,
                quote: quote,
                stamp: item.stamp,
                untilText: item.notice.until.map { Self.clock($0, settings: settings) }
            ), now: now)
        }

        // A check-in already answered leaves Notification Centre.
        let delivered = await EncouragementPost.delivered()
        EncouragementPost.remove(delivered: EncouragementWriter.answered(
            delivered: delivered,
            yesterdayKey: yesterdayKey,
            prayerMarks: prayerMarks,
            practiceMarks: practiceMarks
        ))

        await appreciate(
            dependencies: dependencies,
            wanted: preferences.appreciation,
            todayKey: todayKey,
            todaysPrayers: prayerMarks[todayKey],
            practiceMarks: practiceMarks,
            practicesReadable: practicesReadable,
            listed: listed,
            pending: pending,
            marked: marked,
            urdu: urdu,
            language: language,
            revision: revision,
            resolver: resolver,
            zone: zone,
            now: now
        )
    }

    // MARK: Appreciation

    private func appreciate(
        dependencies: AppDependencies,
        wanted: Bool,
        todayKey: String,
        todaysPrayers: [Prayer: PrayerCompletion]?,
        practiceMarks: [String: Set<String>],
        practicesReadable: Bool,
        listed: Set<String>,
        pending: [String: String],
        marked: Bool,
        urdu: Bool,
        language: String,
        revision: Int,
        resolver: EncouragementQuoteResolver,
        zone: TimeZone,
        now: Date
    ) async {
        var said = (defaults.dictionary(forKey: Stored.said) as? [String: Double]) ?? [:]
        let oldest = now.addingTimeInterval(-Double(EncouragementRules.saidKeptDays) * 86_400).timeIntervalSince1970
        said = said.filter { $0.value >= oldest }
        var noted = (defaults.dictionary(forKey: Stored.noted) as? [String: Double]) ?? [:]
        noted = noted.filter { now.timeIntervalSince1970 - $0.value <= EncouragementRules.notedGrace }

        var earned: [EncouragementNoticeKind] = []
        if wanted {
            // One day more than the longest run counted, so a run that long
            // or longer is known to be beyond counting, and marks no day.
            let days = Array(DayKey.trailing(EncouragementRules.longestRun + 1, endingAt: now, timeZone: zone).reversed())
            var runs: [EncouragementPractice: Int] = [:]
            if EncouragementRules.isComplete(todaysPrayers) {
                guard let log = try? await dependencies.trackerRepository.prayerLog(dayKeys: days) else { return }
                var byDay: [String: [Prayer: PrayerCompletion]] = [:]
                for entry in log { byDay[entry.dayKey, default: [:]][entry.prayer] = entry.completion }
                runs[.prayers] = EncouragementRules.run(over: days) { EncouragementRules.isComplete(byDay[$0]) }
            }
            if practicesReadable {
                runs[.zikr] = EncouragementRules.run(over: days) { EncouragementPlan.zikrDone(marks: practiceMarks[$0]) }
                runs[.practices] = EncouragementRules.run(over: days) {
                    EncouragementPlan.practicesDone(listed: listed, marks: practiceMarks[$0])
                }
            }
            earned = EncouragementPlan.appreciation(dayKey: todayKey, runs: runs)
        }
        let earnedIdentifiers = Set(earned.map(\.identifier))

        // A word planned and no longer earned (the mark was taken off
        // again) is withdrawn, and may be earned afresh. One about the
        // practices stays while their marks cannot be read.
        let withdrawn = pending.keys.filter { identifier in
            guard EncouragementRules.isAppreciation(identifier), !earnedIdentifiers.contains(identifier) else { return false }
            return practicesReadable || !wanted || EncouragementRules.isAppreciation(identifier, of: .prayers)
        }
        EncouragementPost.remove(pending: withdrawn)
        for identifier in withdrawn {
            said[identifier] = nil
            noted[identifier] = nil
        }

        // Of the words that fall due together the first in rank is said;
        // the others are counted as said with it. A refresh that no mark
        // caused says none: it only notes what is already so, and a mark
        // within `notedGrace` says it after all (that refresh may have run
        // while the mark was being written).
        let fresh = EncouragementRules.fresh(earned, said: said, noted: noted, marked: marked, now: now)
        if marked, let first = fresh.first {
            let notice = EncouragementNotice(
                kind: first,
                fireDate: now.addingTimeInterval(EncouragementRules.appreciationDelay),
                turn: ContentPoolDay.number(for: now, timeZone: zone) + first.turnOffset
            )
            let quote = await words(for: first, turn: notice.turn, urdu: urdu, resolver: resolver)
            await EncouragementPost.add(EncouragementWriter.posting(
                for: notice,
                quote: quote,
                stamp: EncouragementWriter.stamp(notice, language: language, revision: revision),
                untilText: nil
            ), now: now)
        }
        for kind in fresh {
            said[kind.identifier] = now.timeIntervalSince1970
            noted[kind.identifier] = marked ? nil : now.timeIntervalSince1970
        }
        defaults.set(said, forKey: Stored.said)
        defaults.set(noted, forKey: Stored.noted)
    }

    // MARK: Pieces

    /// The ayah or narration a notice carries.
    private func words(
        for kind: EncouragementNoticeKind, turn: Int, urdu: Bool, resolver: EncouragementQuoteResolver
    ) async -> EncouragementQuote? {
        await resolver.quote(
            pool: kind.pool, turn: turn, urdu: urdu,
            markaz: ContentPoolsLibrary.shared.document, bundled: EncouragementQuotes.bundled
        )
    }

    /// A clock time in the place's own time and the reader's language. In
    /// Urdu the clock is a left-to-right run of its own, as on the Zikr tab.
    static func clock(_ date: Date, settings: AppSettings) -> String {
        let zone = settings.placeInUse?.timeZone ?? .current
        let text = date.formatted(
            Date.FormatStyle(date: .omitted, time: .shortened, timeZone: zone)
                .locale(LanguageManager.locale(for: settings.language))
        )
        guard settings.language.contentLanguageCode == "ur" else { return text }
        return BookTextDrawing.isolateStart + text + BookTextDrawing.isolateEnd
    }

    /// When the Daily Zikr ends on the days around `now`.
    static func dailyZikrEnds(now: Date, calculator: any PrayerCalculationServicing) -> [Date] {
        guard let session = ZikrSessionRoles.dailySession(in: OfficialZikrSchedule.sessions()) else { return [] }
        let length = TimeInterval(max(session.durationMinutes, 0) * 60)
        return ZikrOccurrences
            .starts(of: session, after: now.addingTimeInterval(-86_400), count: 4, calculator: calculator)
            .map { $0.addingTimeInterval(length) }
    }

    // MARK: A button's answer

    /// Does what a notice's button asked. Called with the app in front, in
    /// the background, or started by the system for this alone.
    func answer(_ answer: EncouragementAnswer, now: Date = Date()) async {
        switch answer.action {
        case EncouragementPost.Action.zikrStart:
            DeepLinkRouter.shared.open(.personalZikr)
        case EncouragementPost.Action.openAyah:
            if let path = answer.ayahPath, let route = AppRoute(path: path) { DeepLinkRouter.shared.open(route) }
        default:
            await inTurn { await self.mark(answer, now: now) }
        }
    }

    private func mark(_ answer: EncouragementAnswer, now: Date) async {
        guard let dependencies = try? await AppRuntime.dependencies() else { return }
        let settings = await dependencies.settingsStore.load()
        // Started for this alone, the app has not set its language yet, and
        // the notices written next must be in it.
        LanguageManager.apply(settings.language)

        switch answer.action {
        case EncouragementPost.Action.pause:
            defaults.set(now, forKey: Stored.prayerPausedAt)
        case EncouragementPost.Action.zikrOnline, EncouragementPost.Action.zikrPersonal:
            guard let dayKey = answer.dayKey, let day = Self.day(forKey: dayKey) else { return }
            let practice = answer.action == EncouragementPost.Action.zikrOnline
                ? EncouragementRules.onlineZikr : EncouragementRules.personalZikr
            let store = MyDayStore.shared
            store.loadIfNeeded()
            guard store.canRead, !store.isMarked(practice, on: day) else { break }
            // The store announces the mark, naming the centre: the notices
            // are planned again below, once.
            guard store.toggleMark(practice, on: day, by: self) else { return }
        case EncouragementPost.Action.makeUpPrayed, EncouragementPost.Action.makeUpQaza:
            // Each prayer the reminder named that still has no mark.
            guard let dayKey = answer.dayKey, !answer.prayers.isEmpty,
                  let log = try? await dependencies.trackerRepository.prayerLog(dayKeys: [dayKey]) else { return }
            var wrote = false
            for prayer in answer.prayers {
                let existing = log.first { $0.prayer == prayer }?.completion
                guard let completion = EncouragementAnswer.completion(for: answer.action, existing: existing) else { continue }
                do {
                    try await dependencies.trackerRepository.savePrayerLog(
                        PrayerLogEntry(dayKey: dayKey, prayer: prayer, completion: completion, updatedAt: now)
                    )
                    wrote = true
                } catch {
                    break
                }
            }
            guard wrote else { return }
            await dependencies.devotionalMetrics.refresh(reference: now)
            DevotionalMarks.changed(by: self)
        default:
            guard let prayer = answer.prayer, let dayKey = answer.dayKey else { return }
            let existing = (try? await dependencies.trackerRepository.prayerLog(dayKeys: [dayKey]))?
                .first { $0.prayer == prayer }?.completion
            guard let completion = EncouragementAnswer.completion(for: answer.action, existing: existing) else { return }
            do {
                try await dependencies.trackerRepository.savePrayerLog(
                    PrayerLogEntry(dayKey: dayKey, prayer: prayer, completion: completion, updatedAt: now)
                )
            } catch {
                return
            }
            await dependencies.devotionalMetrics.refresh(reference: now)
            DevotionalMarks.changed(by: self)
        }
        // In step at once, without waiting for the app to come forward.
        await perform(
            dependencies: dependencies,
            settings: settings,
            schedules: Self.schedules(dependencies: dependencies, settings: settings, now: now),
            marked: answer.action != EncouragementPost.Action.pause,
            now: now
        )
    }

    /// Noon of the day a key names, on the phone's clock: a time safely
    /// inside that day.
    static func day(forKey dayKey: String, timeZone: TimeZone = .current) -> Date? {
        let parts = dayKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    // MARK: Settings

    /// What "Send one now" found to send.
    enum Sample: Equatable {
        case prayer, zikr
        /// Notices are not allowed, or there is no place to work out prayer
        /// times for and no Zikr practice on the list.
        case nothing
    }

    /// Settings > Notifications > Encouragement > Send one now: the
    /// check-in for the prayer whose time it is, as it will come, in about
    /// five seconds; before Fajr, the Zikr check-in. Its buttons work.
    func sendOneNow(dependencies: AppDependencies, settings: AppSettings, now: Date = Date()) async -> Sample {
        guard await dependencies.notifications.notificationsAllowed() else { return .nothing }
        await EncouragementPost.register(EncouragementWording.buttons())
        let zone = TimeZone.current
        let language = settings.language.contentLanguageCode
        let revision = ContentPoolsLibrary.shared.document.revision
        let resolver = EncouragementQuoteResolver(
            quranRepository: dependencies.quranRepository, hadithRepository: dependencies.hadithRepository
        )
        let fire = now.addingTimeInterval(5)
        let turn = ContentPoolDay.number(for: now, timeZone: zone)

        // The prayer whose time it is: the latest of the five to have begun.
        var current: (prayer: Prayer, schedule: PrayerDaySchedule, began: Date)?
        for schedule in Self.schedules(dependencies: dependencies, settings: settings, now: now) {
            for prayer in Prayer.obligatory {
                guard let began = schedule.time(for: prayer), began <= now else { continue }
                if current == nil || began > (current?.began ?? began) { current = (prayer, schedule, began) }
            }
        }
        var notice: EncouragementNotice?
        var sample = Sample.nothing
        if let current, now.timeIntervalSince(current.began) < 86_400,
           let dayKey = EncouragementPlan.dayKey(of: current.prayer, in: current.schedule, keyZone: zone) {
            let kind = EncouragementNoticeKind.prayerCheckIn(prayer: current.prayer, dayKey: dayKey)
            let until = EncouragementPlan.end(of: current.prayer, in: current.schedule)
            notice = EncouragementNotice(
                kind: kind,
                fireDate: fire,
                turn: turn + kind.turnOffset,
                until: until.flatMap { $0 > now ? $0 : nil }
            )
            sample = .prayer
        } else {
            let store = MyDayStore.shared
            store.loadIfNeeded()
            let listed: Set<String> = store.canRead ? Set(store.practices.map(\.id)) : []
            let online = listed.contains(EncouragementRules.onlineZikr)
            let personal = listed.contains(EncouragementRules.personalZikr)
            if online || personal {
                let kind = EncouragementNoticeKind.zikrCheckIn(
                    dayKey: DayKey.make(from: now, timeZone: zone), online: online, personal: personal
                )
                notice = EncouragementNotice(kind: kind, fireDate: fire, turn: turn + kind.turnOffset)
                sample = .zikr
            }
        }
        guard let notice else { return .nothing }
        let quote = await words(for: notice.kind, turn: notice.turn, urdu: language == "ur", resolver: resolver)
        await EncouragementPost.add(EncouragementWriter.posting(
            for: notice,
            identifier: EncouragementPost.sampleIdentifier,
            quote: quote,
            stamp: EncouragementWriter.stamp(notice, language: language, revision: revision),
            untilText: notice.until.map { Self.clock($0, settings: settings) }
        ), now: now)
        return sample
    }
}
