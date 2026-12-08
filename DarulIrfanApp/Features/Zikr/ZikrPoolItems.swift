import CoreGraphics
import Foundation
import Observation

// The day's ayah, hadith and saying on Zikr, at the head of the Zikr tab.
// The Markaz keeps them in pool `zikr` (`ContentPoolsService`); an ayah and a
// narration are references, found here in the app's own text through the
// repositories the readers, Today and Topics read, so a text the Markaz has
// corrected is corrected here as well. What the panel decides from data
// rather than draws is kept in this file, so each rule has a test.
//
// The page's ayah is Qur'an 7:205 (owner, 2026-12-08: "the only ayat that
// needs to be displayed is 7:205"): the pool holds it alone among its ayat,
// and it stands here from the app's own text whenever the pool gives this
// reader no ayah, so the Qur'an face is never another ayah by default.

// MARK: - What the panel shows

/// The day's ayah, or run of ayat: the mushaf's own Arabic, and the Silsila's
/// Akram-ut-Tarajum in the reading language. Never another translation.
struct ZikrPoolAyah: Equatable {
    var surah: Int
    var from: Int
    var to: Int
    /// The mushaf's Arabic, ayah by ayah.
    var arabic: [String]
    /// Akram-ut-Tarajum in the reading language, ayah by ayah.
    var translations: [String]
    var isUrdu: Bool

    /// The reference as Topics writes one: "Qur'an 13:28", "Qur'an 33:41-42".
    var reference: String {
        let raw = from == to ? "\(surah):\(from)" : "\(surah):\(from)-\(to)"
        return AyahRef(raw)?.reference ?? raw
    }
}

/// The day's narration, with the fields Today's Hadith of the Day shows: its
/// text in the reading language, its Arabic, its collection and its number.
struct ZikrPoolHadith: Equatable {
    /// The canonical id, which the collection's reader opens at.
    var id: String
    var book: HadithBook
    var number: String
    var arabic: String?
    var translation: String
    var isUrdu: Bool

    /// The collection's name and the narration's number.
    var reference: String {
        "\(isUrdu ? book.titleUrdu : book.titleEnglish) \(number)"
    }
}

/// The day's saying of the Sheikh, in the reading language, with that
/// language's attribution.
struct ZikrPoolSaying: Equatable {
    var words: String
    var attribution: String?
    var isUrdu: Bool
    /// Where the saying is from, when the Markaz gave a link.
    var link: URL?

    /// Nil when the saying has no words in the reading language: it is not
    /// shown to that reader.
    init?(_ saying: ContentPoolSaying, urdu: Bool) {
        guard let words = Self.given(urdu ? saying.urdu : saying.english) else { return nil }
        self.words = words
        self.attribution = Self.given(urdu ? saying.attributionUrdu : saying.attributionEnglish)
        self.isUrdu = urdu
        self.link = Self.given(saying.link).flatMap { text -> URL? in
            guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http" else { return nil }
            return url
        }
    }

    private static func given(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// The panel's faces, in its order.
enum ZikrPoolFace: String, CaseIterable, Identifiable, Hashable {
    case quran
    case hadith
    case saying

    var id: String { rawValue }

    /// The face's name on its label, as a catalogue key.
    var titleKey: String {
        switch self {
        case .quran: return "Qur'an"
        case .hadith: return "Hadith"
        case .saying: return "Aqwal-e-Sheikh"
        }
    }
}

/// The day's items of pool `zikr`, as this reader is shown them. A kind with
/// nothing for this reader is nil and has no face.
struct ZikrPoolFaces: Equatable {
    var ayah: ZikrPoolAyah? = nil
    var hadith: ZikrPoolHadith? = nil
    var saying: ZikrPoolSaying? = nil

    /// The faces that have an item, in the panel's order.
    var kinds: [ZikrPoolFace] {
        var faces: [ZikrPoolFace] = []
        if ayah != nil { faces.append(.quran) }
        if hadith != nil { faces.append(.hadith) }
        if saying != nil { faces.append(.saying) }
        return faces
    }

    /// Nothing to show: not even the page's own ayah could be read yet.
    var isEmpty: Bool { kinds.isEmpty }

    /// The face showing when `asked` is: that face when it has an item,
    /// otherwise the first that has (Qur'an, when there is an ayah).
    func shown(asked: ZikrPoolFace) -> ZikrPoolFace? {
        let faces = self.kinds
        return faces.contains(asked) ? asked : faces.first
    }

    /// The face `step` places on from `face`; nil past either end.
    func face(from face: ZikrPoolFace, by step: Int) -> ZikrPoolFace? {
        let faces = self.kinds
        guard let index = faces.firstIndex(of: face) else { return nil }
        let next = index + step
        return faces.indices.contains(next) ? faces[next] : nil
    }
}

// MARK: - The panel's rules

enum ZikrPoolRules {
    /// The pool the Zikr tab's head panel shows.
    static let poolID = "zikr"

    /// The page's own ayah, Qur'an 7:205: a reference, read from the mushaf
    /// and Akram-ut-Tarajum as a pool's ayah is. It is the Qur'an face
    /// whenever the pool gives this reader no ayah (no pool yet, none in it,
    /// none that can be read).
    static let standingAyah = ContentPoolItem(
        id: "standing-ayah", content: .ayah(surah: 7, from: 205, to: 205)
    )

    /// A translation, a narration's text and a saying are cut at about ten
    /// lines, so the panel does not push the Our Sheikh card off the first
    /// screen.
    static let cutLines = 10

    /// A run's Arabic is shown whole up to this many letters, which is what
    /// a longer single ayah takes on the panel; a longer run shows its first
    /// ayah, and "more" opens the reader. An ayah is never cut.
    static let wholeRunLetters = 120

    /// The letters of `text`, without its marks, signs and spaces.
    static func letters(in text: String) -> Int {
        text.unicodeScalars.reduce(0) { count, scalar in
            switch scalar.properties.generalCategory {
            case .otherLetter, .modifierLetter, .lowercaseLetter, .uppercaseLetter, .titlecaseLetter:
                return count + 1
            default:
                return count
            }
        }
    }

    /// How many ayat of a run the panel shows: all of them, or the first
    /// alone when the run is too long for the panel.
    static func ayatShown(of arabic: [String]) -> Int {
        guard arabic.count > 1 else { return arabic.count }
        let total = arabic.reduce(0) { sum, ayah in sum + letters(in: ayah) }
        return total <= wholeRunLetters ? arabic.count : 1
    }

    /// The size the Arabic is set at, as a scale of the mushaf face: 13:28's
    /// own size for an ayah as short as it is, and a little smaller as the
    /// Arabic grows longer, so a long ayah leaves room for the Our Sheikh
    /// card under the panel.
    static func arabicScale(letters: Int) -> Double {
        if letters <= 60 { return 1.1 }
        if letters <= 120 { return 0.95 }
        if letters <= 180 { return 0.85 }
        return 0.75
    }

    /// The Arabic of the first `count` ayat, as Today and Topics set a run.
    static func arabic(of ayah: ZikrPoolAyah, first count: Int) -> String {
        ayah.arabic.prefix(max(count, 0)).joined(separator: " ")
    }

    /// The translation of the first `count` ayat, as Today sets one: each
    /// ayah of a run followed by its number, one ayah by itself.
    static func translation(of ayah: ZikrPoolAyah, first count: Int) -> String {
        let shown = Array(ayah.translations.prefix(max(count, 0)))
        guard shown.count > 1 else { return shown.first ?? "" }
        return shown.enumerated().map { index, text in "\(text) (\(ayah.from + index))" }.joined(separator: " ")
    }

    /// A reference with its numbers kept together in right-to-left text.
    static func isolatingNumbers(_ reference: String) -> String {
        reference.replacingOccurrences(
            of: "[0-9]+:[0-9]+(?:-[0-9]+)?", with: "\u{2066}$0\u{2069}", options: .regularExpression
        )
    }

    /// What a swipe across the panel asks for: one face on (1), one back
    /// (-1), or nothing when the finger moved up or down, or not far. A swipe
    /// towards the leading edge shows the next face, in either direction of
    /// reading.
    static func swipeStep(_ translation: CGSize, rightToLeft: Bool) -> Int? {
        let across = translation.width
        guard abs(across) >= 60, abs(across) >= abs(translation.height) * 2.5 else { return nil }
        let towardsLeft = across < 0
        return towardsLeft != rightToLeft ? 1 : -1
    }
}

// MARK: - Finding the day's items

/// Finds the day's items of a pool in the app's own text: pool `zikr` for the
/// Zikr tab's head panel, and pool `today` for Today's daily cards
/// (`TodayDailyItems`). For each kind it starts at the day's item and goes
/// forward, wrapping, to the first that can be shown to this reader: it
/// resolves, and has the reading language.
struct ZikrPoolResolver: Sendable {
    let quranRepository: any QuranRepositoryProtocol
    let hadithRepository: any HadithRepositoryProtocol

    /// Narrations asked of the collection at a time.
    private static let narrationsAtATime = 12

    func faces(of pool: ContentPool?, day: Int, urdu: Bool) async -> ZikrPoolFaces {
        guard let pool else { return ZikrPoolFaces() }
        let dayAyah = await ayah(in: pool.items(of: .ayah), day: day, urdu: urdu)
        let dayHadith = await hadith(in: pool.items(of: .hadith), day: day, urdu: urdu)
        let daySaying = Self.saying(in: pool.items(of: .saying), day: day, urdu: urdu)
        return ZikrPoolFaces(ayah: dayAyah, hadith: dayHadith, saying: daySaying)
    }

    /// The Zikr page's faces: the day's items of its pool, with the page's
    /// own ayah (`ZikrPoolRules.standingAyah`) as the Qur'an face when the
    /// pool gives none. With `ayahAlone` (Phase 1) only the ayah is found:
    /// the panel shows it and its translation, and no other face.
    func zikrPageFaces(of pool: ContentPool?, day: Int, urdu: Bool, ayahAlone: Bool = false) async -> ZikrPoolFaces {
        var found: ZikrPoolFaces
        if ayahAlone {
            found = ZikrPoolFaces(ayah: await ayah(in: pool?.items(of: .ayah) ?? [], day: day, urdu: urdu))
        } else {
            found = await faces(of: pool, day: day, urdu: urdu)
        }
        if found.ayah == nil {
            found.ayah = await ayah(in: [ZikrPoolRules.standingAyah], day: 0, urdu: urdu)
        }
        return found
    }

    func ayah(in items: [ContentPoolItem], day: Int, urdu: Bool) async -> ZikrPoolAyah? {
        await Self.ayah(in: items, day: day, urdu: urdu, repository: quranRepository)
    }

    func hadith(in items: [ContentPoolItem], day: Int, urdu: Bool) async -> ZikrPoolHadith? {
        await Self.hadith(in: items, day: day, urdu: urdu, repository: hadithRepository)
    }

    /// The day's ayah: the mushaf's Arabic for every ayah of the run, and
    /// Akram-ut-Tarajum in the reading language for every one of them, read
    /// from the database as the reader reads it.
    static func ayah(
        in items: [ContentPoolItem],
        day: Int,
        urdu: Bool,
        repository: any QuranRepositoryProtocol
    ) async -> ZikrPoolAyah? {
        let edition = "akram-ut-tarajum-\(urdu ? "ur" : "en")"
        // A surah is read once, however many of the pool's ayat are in it.
        var mushaf: [Int: [Int: String]] = [:]
        var tarajum: [Int: [Int: String]] = [:]
        for item in ContentPoolDay.order(items, day: day) {
            guard case .ayah(let surah, let from, let to) = item.content, from >= 1, to >= from else { continue }
            if mushaf[surah] == nil {
                let ayat = (try? await repository.ayahs(inSurah: surah)) ?? []
                mushaf[surah] = Dictionary(ayat.map { ($0.ayahNumber, $0.textArabic) }, uniquingKeysWith: { first, _ in first })
                let rows = (try? await repository.translations(editionID: edition, surahNumber: surah)) ?? []
                tarajum[surah] = Dictionary(rows.map { ($0.ayahNumber, $0.text) }, uniquingKeysWith: { first, _ in first })
            }
            let numbers = Array(from...to)
            let arabic = numbers.compactMap { Self.given(mushaf[surah]?[$0]) }
            let translations = numbers.compactMap { Self.given(tarajum[surah]?[$0]) }
            guard arabic.count == numbers.count, translations.count == numbers.count else { continue }
            return ZikrPoolAyah(
                surah: surah, from: from, to: to, arabic: arabic, translations: translations, isUrdu: urdu
            )
        }
        return nil
    }

    /// The day's narration, from its bundled collection. An Urdu reader is
    /// shown one only when it has Urdu, another reader only when it has
    /// English: the same texts Today's Hadith of the Day chooses between.
    static func hadith(
        in items: [ContentPoolItem],
        day: Int,
        urdu: Bool,
        repository: any HadithRepositoryProtocol
    ) async -> ZikrPoolHadith? {
        let refs = ContentPoolDay.order(items, day: day).compactMap { item -> String? in
            guard case .hadith(let ref) = item.content else { return nil }
            return ref
        }
        guard !refs.isEmpty else { return nil }
        let books = (try? await repository.books()) ?? []
        var start = 0
        while start < refs.count {
            let asked = Array(refs[start..<min(start + narrationsAtATime, refs.count)])
            // They come back in the order asked for; one the collection does
            // not have is left out.
            let entries = (try? await repository.entries(canonicalIDs: asked)) ?? []
            for entry in entries {
                guard let book = books.first(where: { $0.id == entry.bookID }),
                      let text = Self.given(urdu ? entry.textUrdu : entry.textEnglish) else { continue }
                return ZikrPoolHadith(
                    id: entry.canonicalID, book: book, number: entry.displayNumber,
                    arabic: Self.given(entry.textArabic), translation: text, isUrdu: urdu
                )
            }
            start += asked.count
        }
        return nil
    }

    /// The day's saying: the first, from the day's own, with words in the
    /// reading language.
    static func saying(in items: [ContentPoolItem], day: Int, urdu: Bool) -> ZikrPoolSaying? {
        ContentPoolDay.item(of: items, day: day) { item -> ZikrPoolSaying? in
            guard case .saying(let saying) = item.content else { return nil }
            return ZikrPoolSaying(saying, urdu: urdu)
        }
    }

    /// `text` as it is, unless it is blank.
    private static func given(_ text: String?) -> String? {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }
}

// MARK: - The panel's state

/// What the head panel shows: the day's items once they are found, with the
/// page's own ayah, Qur'an 7:205, as the Qur'an face whenever the pool gives
/// none; and only the seal for the moment before, or while the app's own text
/// cannot be read yet.
///
/// Phase 1 shows the ayah and its translation alone (owner, 2026-12-08:
/// "Quran, Hadith, aqwal-e-sheikh tabs on top which needs to be removed and
/// only show ayat and translation"): no narration, no saying, and so no
/// labels to choose between. The full app has the three faces.
@Observable
@MainActor
final class ZikrPoolPanelModel {
    enum Shown: Equatable {
        /// The faces are being found, or nothing could be read yet.
        case finding
        case faces(ZikrPoolFaces)
    }

    private(set) var shown = Shown.finding

    private let resolver: ZikrPoolResolver
    /// The tests' own answer to "is this the full app?"; nil asks the app.
    private let fullAppOverride: Bool?
    private var showsFullApp: Bool { fullAppOverride ?? AppPhase.shared.showsFullApp }
    /// What `shown` was found for.
    @ObservationIgnored private var foundFor: Key?
    @ObservationIgnored private var asking = 0

    private struct Key: Equatable {
        let day: Int
        let urdu: Bool
        let pool: ContentPool?
        let ayahAlone: Bool
    }

    init(
        quranRepository: any QuranRepositoryProtocol,
        hadithRepository: any HadithRepositoryProtocol,
        fullApp: Bool? = nil
    ) {
        resolver = ZikrPoolResolver(quranRepository: quranRepository, hadithRepository: hadithRepository)
        fullAppOverride = fullApp
    }

    /// Finds the day's items again when the day, the reading language, the
    /// pool, or the app's phase is another than the one they were found for.
    /// The day is the phone's own calendar date, so it changes at local
    /// midnight.
    func load(document: ContentPoolsDocument, urdu: Bool, on date: Date = Date()) async {
        let key = Key(
            day: ContentPoolDay.number(for: date), urdu: urdu,
            pool: document.pool(ZikrPoolRules.poolID), ayahAlone: !showsFullApp
        )
        guard key != foundFor else { return }
        asking += 1
        let request = asking
        let faces = await resolver.zikrPageFaces(
            of: key.pool, day: key.day, urdu: urdu, ayahAlone: key.ayahAlone
        )
        // A later question has been asked since: its answer stands.
        guard request == asking else { return }
        guard !faces.isEmpty else {
            // Not even the page's own ayah could be read (the app's text is
            // still being put in place): the seal stays, and the next time
            // the page asks, it is looked for again.
            foundFor = nil
            if shown != .finding { shown = .finding }
            return
        }
        foundFor = key
        let next = Shown.faces(faces)
        if next != shown { shown = next }
    }
}
