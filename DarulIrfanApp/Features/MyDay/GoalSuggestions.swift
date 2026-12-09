import Foundation
import Observation

// Your Goals' suggestions (owner, 9 December 2026: "Your suggested goals are
// almost the same already in Self Accountability so they must be different
// like Give Sadqah, Offer Nafl Prayer, Recite Suarh Kahaf on Jummah, Recite
// Surah Mult before sleeping etc with direct link to Quran").
//
// One small list, of references only: a passage of the Qur'an by its surah
// and ayat, a narration by its canonical identifier and the number its
// collection prints, a page of one of the Silsila's books by the book's id
// and the page. Their text is read where it is opened, from what the app
// carries; none of it is written here. No suggestion is one of
// Self-accountability's practices, and none leads to one.
//
// An added suggestion is a goal like any other (`DayTask`), repeating as the
// suggestion falls, that keeps the id of the suggestion it came from. Its name
// then follows the app's language until the person gives it a name of their
// own, a passage of the Qur'an it rests on opens from its row, and a goal of
// reciting a passage is ticked by itself when the passage is read to its end
// in the app's reader on a day the goal falls (`GoalTicks`).

/// Ayat `first` to `last` of one surah of the Qur'an.
struct QuranPassage: Hashable, Sendable {
    let surah: Int
    let first: Int
    let last: Int

    /// "Qur'an 2:255" or "Qur'an 2:285-286", in the language in use.
    func reference(inUse strings: Bundle = .main) -> String {
        first == last
            ? GoalText.format("Qur'an %lld:%lld", surah, first, inUse: strings)
            : GoalText.format("Qur'an %lld:%lld-%lld", surah, first, last, inUse: strings)
    }
}

/// A narration: its canonical identifier, and its number as its collection
/// prints it.
struct HadithReference: Hashable, Sendable {
    /// `bookID|...|sourceSequence`: an identifier, never a number to count
    /// with (the number printed is `number`).
    let canonicalID: String
    /// As the collection prints it, e.g. "2588".
    let number: String

    /// The collection, e.g. "muslim".
    var bookID: String {
        canonicalID.split(separator: "|").first.map(String.init) ?? canonicalID
    }

    /// "Sahih Muslim 2588": the collection's name in the language in use, as
    /// the hadith reader names a narration. Nil without the collection.
    func reference(in book: HadithBook?, urdu: Bool) -> String? {
        guard let book else { return nil }
        return book.title(languageCode: urdu ? "ur" : "en") + " " + number
    }
}

/// A printed page of one of the Silsila's books.
struct BookPageReference: Hashable, Sendable {
    /// Its `library_items.json` id.
    let bookID: String
    let page: Int

    /// "Laiha-e-Amal, p. 18", the book's name in the language in use. Nil
    /// without the book.
    func reference(in item: ContentItem?, urdu: Bool, inUse strings: Bundle = .main) -> String? {
        guard let item else { return nil }
        return GoalText.format("%@, p. %@", WorkTitle(item, urduInterface: urdu).text, String(page), inUse: strings)
    }
}

/// What a suggestion rests on; each opens in the app.
enum GoalReference: Hashable, Sendable {
    case quran(QuranPassage)
    case hadith(HadithReference)
    case book(BookPageReference)
}

/// How often a suggestion's goal falls.
enum GoalFrequency: Sendable {
    case daily
    /// Each Friday, Jumu'ah.
    case fridays
    /// Once a week, on the weekday it was added.
    case weekly

    /// As the suggestions show it.
    var title: String {
        switch self {
        case .daily: return "Every day"
        case .fridays: return "Every Friday"
        case .weekly: return "Every week"
        }
    }
}

struct GoalSuggestion: Identifiable, Hashable, Sendable {
    /// Kept in the goal made from it (`DayTask.suggestion`).
    let id: String
    /// Its name in English: the key of its name in the app's strings.
    let title: String
    let frequency: GoalFrequency
    var quran: [QuranPassage] = []
    var hadith: [HadithReference] = []
    var book: BookPageReference? = nil
    /// Reciting its passage is the goal itself, so reading the passage to its
    /// end ticks it. Otherwise its passages are what it rests on, and reading
    /// them ticks nothing.
    var recites = false

    /// The passage whose reading is the goal, if reading one is.
    var recitation: QuranPassage? { recites ? quran.first : nil }

    /// What it rests on, the Qur'an first.
    var references: [GoalReference] {
        quran.map(GoalReference.quran) + hadith.map(GoalReference.hadith) + (book.map { [GoalReference.book($0)] } ?? [])
    }
}

enum GoalSuggestions {
    /// At most this many are offered at a time.
    static let offeredAtOnce = 5

    /// Friday in the Gregorian calendar's numbering (Sunday is 1), as
    /// `MyDayCalendar.isJumuah` counts it.
    private static let friday = 6

    /// In the order they are offered. Each narration was found in the
    /// collection the app carries and read there before its id was written.
    /// Sadaqah and Nafl prayer fall once a week (owner, 9 December 2026:
    /// "Sadqah weekly, nafl prayer weekly, everything else as is").
    static let all: [GoalSuggestion] = [
        GoalSuggestion(
            id: "give-sadaqah",
            title: "Give Sadaqah",
            frequency: .weekly,
            quran: [QuranPassage(surah: 2, first: 261, last: 261)],
            hadith: [HadithReference(canonicalID: "muslim|6592|6593", number: "2588")]
        ),
        GoalSuggestion(
            id: "nafl-prayer",
            title: "Offer Nafl prayer",
            frequency: .weekly,
            hadith: [HadithReference(canonicalID: "bukhari|6502|6526", number: "6502")]
        ),
        GoalSuggestion(
            id: "al-kahf-on-friday",
            title: "Recite Surah Al-Kahf on Friday",
            frequency: .fridays,
            quran: [QuranPassage(surah: 18, first: 1, last: 110)],
            recites: true
        ),
        GoalSuggestion(
            id: "al-mulk-before-sleeping",
            title: "Recite Surah Al-Mulk before sleeping",
            frequency: .daily,
            quran: [QuranPassage(surah: 67, first: 1, last: 30)],
            hadith: [
                HadithReference(canonicalID: "tirmidhi|2892|2922", number: "2892"),
                HadithReference(canonicalID: "tirmidhi|2891|2921", number: "2891"),
            ],
            recites: true
        ),
        GoalSuggestion(
            id: "ayat-al-kursi-before-sleeping",
            title: "Recite Ayat al-Kursi before sleeping",
            frequency: .daily,
            quran: [QuranPassage(surah: 2, first: 255, last: 255)],
            hadith: [HadithReference(canonicalID: "bukhari|2311|2322", number: "2311")],
            recites: true
        ),
        GoalSuggestion(
            id: "last-two-ayat-of-al-baqarah",
            title: "Recite the last two ayat of Surah Al-Baqarah at night",
            frequency: .daily,
            quran: [QuranPassage(surah: 2, first: 285, last: 286)],
            hadith: [HadithReference(canonicalID: "bukhari|5009|5027", number: "5009")],
            recites: true
        ),
        GoalSuggestion(
            id: "good-to-parents",
            title: "Be good to your parents",
            frequency: .daily,
            quran: [QuranPassage(surah: 17, first: 23, last: 24)]
        ),
        GoalSuggestion(
            id: "ties-with-relatives",
            title: "Keep ties with your relatives",
            frequency: .weekly,
            hadith: [HadithReference(canonicalID: "bukhari|5986|6010", number: "5986")]
        ),
        GoalSuggestion(
            id: "silsila-books",
            title: "Read the Silsila's books",
            frequency: .weekly,
            book: BookPageReference(bookID: "book-ocr-laiha-e-amal", page: 18)
        ),
    ]

    static func suggestion(id: String?) -> GoalSuggestion? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }

    // MARK: Offering and adding

    /// The suggestions offered: up to five not on the person's list yet, in
    /// the list's order. One whose goal was deleted is offered again.
    static func offered(in document: MyDayDocument) -> [GoalSuggestion] {
        let added = Set(document.tasks.compactMap(\.suggestion))
        return Array(all.filter { !added.contains($0.id) }.prefix(offeredAtOnce))
    }

    /// The goal an added suggestion becomes, at any time of day: every day
    /// from today; every week from today; or each Friday from the coming one,
    /// today when today is a Friday. Days are My Day's own (`MyDayCalendar`).
    static func goal(
        from suggestion: GoalSuggestion,
        now: Date = Date(),
        calendar: Calendar = MyDayCalendar.calendar()
    ) -> DayTask {
        let today = calendar.startOfDay(for: now)
        var start = today
        let rule: DayTaskRepeat
        switch suggestion.frequency {
        case .daily:
            rule = .daily
        case .weekly:
            rule = .weekly
        case .fridays:
            rule = .weekly
            let ahead = (friday - calendar.component(.weekday, from: today) + 7) % 7
            if let coming = calendar.date(byAdding: .day, value: ahead, to: today) {
                start = calendar.startOfDay(for: coming)
            }
        }
        var goal = DayTask(title: suggestion.title, startDay: start, repeatRule: rule)
        goal.suggestion = suggestion.id
        goal.createdAt = now
        return goal
    }

    // MARK: The goal's name

    /// The suggestion's name in every language of the app, the catalogue's
    /// key (the English) among them.
    static func ownNames(of suggestion: GoalSuggestion, app: Bundle = .main) -> Set<String> {
        var names: Set<String> = [suggestion.title]
        for code in app.localizations {
            guard let path = app.path(forResource: code, ofType: "lproj"), let strings = Bundle(path: path) else { continue }
            names.insert(strings.localizedString(forKey: suggestion.title, value: suggestion.title, table: nil))
        }
        return names
    }

    /// The suggestion a goal is still named after: the one it was made from,
    /// while its name (or `name`) is that suggestion's own in a language of
    /// the app. Nil for any other goal, and once the person has named it.
    static func naming(_ goal: DayTask, as name: String? = nil, app: Bundle = .main) -> GoalSuggestion? {
        guard let origin = suggestion(id: goal.suggestion) else { return nil }
        let held = (name ?? goal.title).trimmingCharacters(in: .whitespacesAndNewlines)
        return ownNames(of: origin, app: app).contains(held) ? origin : nil
    }

    /// A goal's name as it is shown, on My Day and in its reminders: the
    /// suggestion's name in the language in use while the goal is still named
    /// after it, and otherwise the name it holds.
    static func shownTitle(of goal: DayTask, app: Bundle = .main, inUse: Bundle = .main) -> String {
        guard let suggestion = naming(goal, app: app) else { return goal.title }
        return inUse.localizedString(forKey: suggestion.title, value: suggestion.title, table: nil)
    }

    /// The name to keep when the editor is saved with `typed`: the
    /// suggestion's key while the name is still the suggestion's own (the
    /// editor shows it in the language in use, and it must go on following
    /// the language), and otherwise what was typed.
    static func titleToKeep(_ typed: String, for goal: DayTask?, app: Bundle = .main) -> String {
        guard let goal, let suggestion = naming(goal, as: typed, app: app) else { return typed }
        return suggestion.title
    }

    // MARK: The way to the Qur'an

    /// The passage a goal's row opens: the one it is about reciting, or the
    /// first it rests on. Nil for a goal not made from a suggestion with one.
    static func passage(of goal: DayTask) -> QuranPassage? {
        suggestion(id: goal.suggestion)?.quran.first
    }

    /// The passage whose reading is the goal itself, for a goal made from
    /// such a suggestion: the goal the reader ticks (`GoalTicks`).
    static func recitation(of goal: DayTask) -> QuranPassage? {
        suggestion(id: goal.suggestion)?.recitation
    }

    /// Opens a passage in the Qur'an reader, at its first ayah: the app's own
    /// router unless another is given.
    @MainActor
    static func open(_ passage: QuranPassage, router: DeepLinkRouter? = nil) {
        (router ?? .shared).open(.quranAyah(surah: passage.surah, ayah: passage.first))
    }

    /// What the way to a passage says to VoiceOver, with the surah's name as
    /// the app gives it in the language in use: "Open Surah Al-Mulk", "Open
    /// Surah Al-Baqara, Ayah 255", "Open Surah Al-Baqara, Ayat 285-286".
    static func openLabel(for passage: QuranPassage, urdu: Bool, inUse strings: Bundle = .main) -> String {
        let surah = surahs[passage.surah]
        let name = surah.map { urdu ? $0.nameArabic : $0.nameTransliterated } ?? String(passage.surah)
        if passage.first == 1, let surah, passage.last >= surah.ayahCount {
            return GoalText.format("Open Surah %@", name, inUse: strings)
        }
        if passage.first == passage.last {
            return GoalText.format("Open Surah %@, Ayah %lld", name, passage.first, inUse: strings)
        }
        return GoalText.format("Open Surah %@, Ayat %lld-%lld", name, passage.first, passage.last, inUse: strings)
    }

    /// The surahs as the app carries them, by number: names and lengths.
    static let surahs: [Int: QuranSurah] = Dictionary(
        SeedBundle.quranSurahs().map { ($0.id, $0) },
        uniquingKeysWith: { first, _ in first }
    )
}

/// The app's strings with their values put in, in the language in use, the
/// numbers in Western digits in every language.
enum GoalText {
    static func format(_ key: String, _ values: CVarArg..., inUse strings: Bundle = .main) -> String {
        let pattern = strings.localizedString(forKey: key, value: key, table: nil)
        return String(format: pattern, locale: Locale(identifier: "en_US_POSIX"), arguments: values)
    }
}

// MARK: - Ticked by the reader

/// A goal of reciting a passage, ticked by itself (owner's list of 9
/// December 2026): on a day the goal falls, when the person reads the passage
/// to its end in the app's reader that day. The reader says so in two ways
/// (`PracticeAutoMarker`): the place it keeps, the ayah at the top of the
/// screen once it has stayed there a moment, is the passage's last ayah (for
/// Ayat al-Kursi, that ayah reached); or the end of the surah came onto the
/// screen after the reader had scrolled into the surah, for a passage that
/// closes its surah. It cannot tell whether the ayat on the screen were read,
/// only that they were reached. The hand has the last word: a tick taken off
/// is not put back that day.
enum GoalTicks {
    /// The document with the day's tick on each goal made from a suggestion
    /// whose passage is the goal, due on the day of `now`, not ticked that day
    /// and not unticked by hand that day, whose passage `reached` says was
    /// read to its end. Nil when no goal changes.
    static func ticking(
        _ document: MyDayDocument,
        at now: Date,
        calendar: Calendar = .current,
        reached: (QuranPassage) -> Bool
    ) -> MyDayDocument? {
        let dayKey = DayKey.make(from: now, timeZone: calendar.timeZone)
        var candidate = document
        var changed = false
        for index in candidate.tasks.indices {
            let goal = candidate.tasks[index]
            guard let passage = GoalSuggestions.recitation(of: goal),
                  goal.occurs(on: now, calendar: calendar),
                  !goal.completedDays.contains(dayKey),
                  !goal.handClearedDays.contains(dayKey),
                  reached(passage) else { continue }
            candidate.tasks[index].completedDays.insert(dayKey)
            changed = true
        }
        return changed ? candidate : nil
    }

    /// A goal after one tap by hand: ticked on that day, or its tick taken
    /// off. A tick taken off a goal the reader ticks is remembered, so the
    /// reader does not put it back that day.
    static func toggledByHand(_ goal: DayTask, dayKey: String) -> DayTask {
        var goal = goal
        if goal.completedDays.contains(dayKey) {
            goal.completedDays.remove(dayKey)
            if GoalSuggestions.recitation(of: goal) != nil {
                goal.handClearedDays.insert(dayKey)
            }
        } else {
            goal.completedDays.insert(dayKey)
            goal.handClearedDays.remove(dayKey)
        }
        return goal
    }

    /// The reader's kept place, `surah:ayah`, is the passage's last ayah.
    static func placeReaches(_ passage: QuranPassage, surah: Int, ayah: Int) -> Bool {
        passage.surah == surah && passage.last == ayah
    }

    /// The end of a surah of `ayahCount` ayat is the end of a passage that
    /// closes that surah.
    static func surahEndReaches(_ passage: QuranPassage, surah: Int, ayahCount: Int) -> Bool {
        passage.surah == surah && passage.last >= ayahCount
    }
}

extension Notification.Name {
    /// The reader ticked one of the person's goals: its reminders are planned
    /// again, so one already done today is not sent. Posted on the main thread
    /// after the tick is saved; no object, no user info.
    static let myDayGoalsTickedByApp = Notification.Name("DarulIrfan.myDayGoalsTickedByApp")
}

// MARK: - The references' names

/// The names the suggestions' references are shown with: the hadith
/// collections' and the Silsila's books', read once from what the app
/// carries, away from the screen.
@MainActor
@Observable
final class GoalReferenceNames {
    static let shared = GoalReferenceNames()

    private(set) var collections: [String: HadithBook] = [:]
    private(set) var works: [String: ContentItem] = [:]
    private(set) var isLoaded = false
    @ObservationIgnored private var loading: Task<Void, Never>?

    func load() async {
        guard !isLoaded else { return }
        if loading == nil {
            loading = Task {
                let found = await Task.detached(priority: .userInitiated) { GoalReferenceNames.read() }.value
                collections = found.collections
                works = found.works
                isLoaded = true
            }
        }
        await loading?.value
    }

    nonisolated private static func read() -> (collections: [String: HadithBook], works: [String: ContentItem]) {
        let books = Set(GoalSuggestions.all.flatMap { $0.hadith.map(\.bookID) })
        let titles = Set(GoalSuggestions.all.compactMap { $0.book?.bookID })
        var collections: [String: HadithBook] = [:]
        for book in SeedBundle.hadithCatalog()?.books ?? [] where books.contains(book.id) {
            collections[book.id] = book
        }
        var works: [String: ContentItem] = [:]
        for item in SeedBundle.libraryItems() where titles.contains(item.id) {
            works[item.id] = item
        }
        return (collections, works)
    }
}
