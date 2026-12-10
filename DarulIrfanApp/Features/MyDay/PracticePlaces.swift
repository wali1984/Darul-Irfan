import Foundation

// Where each practice of Self-accountability is done in the app (owner, 8
// December 2026: "All items in Self accountability to be similar to current
// your personal Daily Zikr card with an option to either open or redirect to
// correct places"; "Istagfhar and Durood Sharif shouold open Tasbih counter
// with option to set counter and save it for next time"; "Tilawat ( Read
// Quran) shouold open Quran section in App"; "Online Zikr with Shiekh-ul-
// Mukararm to open Zikr page / Five prayers should open prayer tracker").
//
// A practice's card opens its place; the card's own tick marks the day by
// hand, as before. Tahajjud and the person's own practices have no place in
// the app: their cards only mark. Android PracticePlaces.

/// Where a practice's card leads.
enum PracticePlace: Equatable, Sendable {
    /// The practice's own Tasbih counter (`PracticeCounters`).
    case counter
    /// The prayer tracker, a year back.
    case prayerTracker
    /// Your Daily Personal Zikr.
    case personalZikr
    /// A tab of the app: the Zikr page, the Qur'an.
    case tab(AppRoute)

    /// The place of one of the form's practices; nil for Tahajjud and for
    /// a practice of the person's own.
    static func of(_ practiceID: String) -> PracticePlace? {
        switch practiceID {
        case "istighfar", "durood": return .counter
        case "congregation": return .prayerTracker
        case "personal-zikr": return .personalZikr
        case "online-zikr": return .tab(.zikr(session: nil))
        case "tilawat": return .tab(.quran(surah: nil, ayah: nil))
        default: return nil
        }
    }
}

extension Notification.Name {
    /// A Tasbih counter reached the number set on it, for the first time
    /// since it was opened or set going again. `userInfo` holds the
    /// counter's id under `PracticeCounters.counterIDKey`.
    static let tasbihTargetReached = Notification.Name("di.tasbih.targetReached")
}

/// The Tasbih counters that keep Istighfar and Durood Sharif: one each, the
/// person's own counter like any other (it is in the Tasbih list too, where
/// it may be renamed), made the first time the practice's card opens it and
/// named after the practice. The number the person sets on it (its target)
/// is kept with it for next time. Each day it begins afresh: opened from the
/// card on a later day, the count before goes to its lifetime total, as the
/// counter's own reset does. Reaching the number marks the practice for the
/// day (`PracticeAutoMarker.tasbihTargetReached`). Which counter keeps which
/// practice is remembered on this phone only.
///
/// The counter's name follows the app's language while it is the practice's
/// own (`shownTitle`): an Urdu reader is not shown "Istighfar" in English
/// letters because the counter happened to be made while the app was in
/// English. A name the person types in its place stays as they typed it. A
/// counter made under the practice's name before it was renamed is still the
/// practice's own, and is shown under the new name (`formerTitles`).
enum PracticeCounters {
    static let defaultsKey = "myday.practiceCounters"
    /// Where `Notification.Name.tasbihTargetReached` carries the counter.
    static let counterIDKey = "counterID"
    /// The practices a counter keeps.
    static let practiceIDs = ["istighfar", "durood"]
    /// The names the practices had before the owner's of 9 December 2026, as
    /// catalogue keys the catalogue keeps: a counter made under one of them,
    /// in any language of the app, still counts as named after its practice.
    static let formerTitles: [String: [String]] = [
        "istighfar": ["Istighfar"],
        "durood": ["Durood Sharif"],
    ]

    /// The counter kept for the practice, if one was made.
    static func counterID(for practiceID: String, defaults: UserDefaults = .standard) -> UUID? {
        links(defaults)[practiceID].flatMap(UUID.init(uuidString:))
    }

    /// The practice a counter keeps, if it keeps one.
    static func practiceID(forCounter counterID: UUID, defaults: UserDefaults = .standard) -> String? {
        let id = counterID.uuidString
        return links(defaults).first { $0.value == id && practiceIDs.contains($0.key) }?.key
    }

    static func link(_ practiceID: String, to counterID: UUID, defaults: UserDefaults = .standard) {
        guard practiceIDs.contains(practiceID) else { return }
        var all = links(defaults)
        all[practiceID] = counterID.uuidString
        defaults.set(all, forKey: defaultsKey)
    }

    /// The counter as it begins a new day: the count of an earlier day added
    /// to its lifetime total and the count back at nothing. Nil when there is
    /// nothing to begin afresh: no count, or a count made today.
    static func startingDay(_ counter: TasbihCounter, now: Date, calendar: Calendar = .current) -> TasbihCounter? {
        guard counter.count > 0, !calendar.isDate(counter.updatedAt, inSameDayAs: now) else { return nil }
        var fresh = counter
        fresh.lifetimeCount += counter.count
        fresh.count = 0
        fresh.updatedAt = now
        return fresh
    }

    /// Whether the counter's count was made today, so it can be shown as
    /// today's.
    static func countsToday(_ counter: TasbihCounter, now: Date, calendar: Calendar = .current) -> Bool {
        counter.count > 0 && calendar.isDate(counter.updatedAt, inSameDayAs: now)
    }

    /// The practice's counter, ready for today: the one kept for it, begun
    /// afresh when its count is from an earlier day; or, the first time (or
    /// after the person deleted it), a new one named after the practice
    /// with no number set yet. The name kept is the practice's catalogue
    /// key, whatever language the app is in: `shownTitle` puts it in the
    /// language in use.
    static func counter(
        for practiceID: String,
        repository: any TrackerRepositoryProtocol,
        defaults: UserDefaults = .standard,
        now: Date = Date(),
        calendar: Calendar = .current
    ) async throws -> TasbihCounter {
        guard let practice = Self.practice(practiceID) else { throw CocoaError(.featureUnsupported) }
        let counters = try await repository.tasbihCounters()
        if let id = counterID(for: practiceID, defaults: defaults),
           let kept = counters.first(where: { $0.id == id }) {
            guard let fresh = startingDay(kept, now: now, calendar: calendar) else { return kept }
            try await repository.saveTasbihCounter(fresh)
            return fresh
        }
        let made = TasbihCounter(id: UUID(), title: practice.title, target: nil, count: 0, lifetimeCount: 0, updatedAt: now)
        try await repository.saveTasbihCounter(made)
        link(practiceID, to: made.id, defaults: defaults)
        return made
    }

    // MARK: The counter's name

    /// One of the practices a counter keeps.
    static func practice(_ practiceID: String) -> AccountabilityPractice? {
        guard practiceIDs.contains(practiceID) else { return nil }
        return SelfAccountability.builtIn.first { $0.id == practiceID }
    }

    /// The practice's name in every language of the app, the catalogue's
    /// key (the English) among them, and the same for each name it had
    /// before (`formerTitles`).
    static func ownNames(of practice: AccountabilityPractice, app: Bundle = .main) -> Set<String> {
        let keys = [practice.title] + (formerTitles[practice.id] ?? [])
        var names = Set(keys)
        for code in app.localizations {
            guard let path = app.path(forResource: code, ofType: "lproj"), let strings = Bundle(path: path) else { continue }
            for key in keys {
                names.insert(strings.localizedString(forKey: key, value: key, table: nil))
            }
        }
        return names
    }

    /// The practice a counter is still named after: the practice it keeps,
    /// while its name is that practice's own in any language of the app. So
    /// a counter made when the name was kept in the language then in use
    /// counts as well. Nil for every other counter, and once the person has
    /// given this one a name of their own.
    static func practiceNaming(
        _ counter: TasbihCounter,
        as name: String? = nil,
        defaults: UserDefaults = .standard,
        app: Bundle = .main
    ) -> AccountabilityPractice? {
        guard let kept = Self.practiceID(forCounter: counter.id, defaults: defaults),
              let practice = Self.practice(kept) else { return nil }
        let held = (name ?? counter.title).trimmingCharacters(in: .whitespacesAndNewlines)
        return ownNames(of: practice, app: app).contains(held) ? practice : nil
    }

    /// The counter's name as it is shown: the practice's name in the
    /// language in use while the counter is still named after its practice,
    /// and otherwise the name it holds (any other counter; a name the
    /// person typed).
    static func shownTitle(
        of counter: TasbihCounter,
        defaults: UserDefaults = .standard,
        app: Bundle = .main,
        inUse: Bundle = .main
    ) -> String {
        guard let practice = practiceNaming(counter, defaults: defaults, app: app) else { return counter.title }
        return inUse.localizedString(forKey: practice.title, value: practice.title, table: nil)
    }

    /// The name to keep when the counter's editor is saved with `typed` in
    /// its name: the practice's catalogue key while the name is still the
    /// practice's own (the editor shows it in the language in use, and it
    /// must go on following the language), and otherwise what was typed.
    static func titleToKeep(
        _ typed: String,
        for counter: TasbihCounter?,
        defaults: UserDefaults = .standard,
        app: Bundle = .main
    ) -> String {
        guard let counter, let practice = practiceNaming(counter, as: typed, defaults: defaults, app: app) else { return typed }
        return practice.title
    }

    /// The counters kept for the practices, by practice: what their cards
    /// show. Empty when the counters cannot be read.
    static func kept(repository: any TrackerRepositoryProtocol, defaults: UserDefaults = .standard) async -> [String: TasbihCounter] {
        let all = links(defaults)
        guard !all.isEmpty, let counters = try? await repository.tasbihCounters() else { return [:] }
        var kept: [String: TasbihCounter] = [:]
        for practiceID in practiceIDs {
            guard let id = all[practiceID], let counter = counters.first(where: { $0.id.uuidString == id }) else { continue }
            kept[practiceID] = counter
        }
        return kept
    }

    private static func links(_ defaults: UserDefaults) -> [String: String] {
        (defaults.dictionary(forKey: defaultsKey) as? [String: String]) ?? [:]
    }
}
