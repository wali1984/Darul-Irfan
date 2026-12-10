import Foundation
import Observation

/// Backs the daily companion cards at the top of the Today tab. Everything is
/// on the phone and offline; selection is deterministic by date, so the whole
/// ummah sees the same "today's ayah" and screenshots are clean.
///
/// The ayah, the narration and the saying are the day's items of pool
/// `today`, which the Markaz keeps (`TodayDailyItems`); each falls back to
/// the bundled list its card showed before when the pool gives none this
/// reader can be shown. The dua, the Name and the zikr are chosen from their
/// bundled lists via `DailySelector`, as always.
@Observable
@MainActor
final class TodayDailyViewModel {
    private let appState: AppState
    private let quranRepository: (any QuranRepositoryProtocol)?
    private let hadithRepository: (any HadithRepositoryProtocol)?
    private let mediaService = MemberGroupService()
    /// The copy of the Markaz's pools in use, read when a day's cards are
    /// chosen.
    private let poolsInUse: @MainActor () -> ContentPoolsDocument
    /// The copy the cards showing were chosen from. One copy for a whole
    /// load, so the day's ayah, narration and saying come from the same one;
    /// a newer copy changes the cards when Today is next drawn, never while
    /// it is being read.
    @ObservationIgnored private var pools = ContentPoolsDocument.empty
    /// Counts the loads, so one that a later load overtook writes nothing.
    @ObservationIgnored private var loads = 0

    /// The day's hadith: one of the narrations the topics cite (each checked
    /// against its collection), in the reading language where it has one.
    struct HadithOfTheDay: Equatable {
        var id: String
        var book: HadithBook?
        var number: String
        var arabic: String?
        var translation: String?
        var translationIsUrdu: Bool
    }

    private(set) var hadith: HadithOfTheDay?
    /// What the Super admin published for today.
    private let mediaState = TodayMediaState()
    var media: [DailyMediaItem] { mediaState.items }
    var mediaFailed: Bool { mediaState.failed }
    var mediaLoading: Bool { mediaState.loading }

    /// The day's ayah as the reader shows it: the mushaf's own Arabic, the
    /// Silsila's Akram-ut-Tarajum in the reading language, a full reference,
    /// a short verbatim tafsir excerpt and any bayan on the verses.
    struct SilsilaAyah: Equatable {
        var arabic: String
        var translation: String?
        /// "Akram-ut-Tarajum" in the app language.
        var translationEdition: String
        /// e.g. "Surah Al-Baqarah (2), Ayat 255" in the app language.
        var reference: String
        var surahNameArabic: String
        var tafsirExcerpt: String?
        var tafsirTitle: String?
        var isUrdu: Bool
        var bayan: AyahBayanLink?
    }

    private(set) var silsilaAyah: SilsilaAyah?

    private(set) var ayah: DailyAyah?
    private(set) var dua: Dua?
    private(set) var name: NameOfAllah?
    private(set) var aqwal: DailyInspiration?
    private(set) var dhikr: DailyDhikr?
    private(set) var isLoaded = false
    /// The local day the cards were chosen for.
    private(set) var loadedDay: Int?

    init(
        appState: AppState, quranRepository: (any QuranRepositoryProtocol)? = nil,
        hadithRepository: (any HadithRepositoryProtocol)? = nil,
        poolsInUse: @escaping @MainActor () -> ContentPoolsDocument = { ContentPoolsLibrary.shared.document }
    ) {
        self.appState = appState
        self.quranRepository = quranRepository
        self.hadithRepository = hadithRepository
        self.poolsInUse = poolsInUse
    }

    /// What was published for a card today: a picture, or for the saying's
    /// card also words alone (`DailyMediaItem.cardItem`).
    func picture(for slot: DailyMediaItem.Slot) -> DailyMediaItem? {
        DailyMediaItem.cardItem(media, for: slot)
    }

    var announcements: [DailyMediaItem] { media.filter { $0.slot == .announcement } }

    /// What opens over the page: the day's quote, or an announcement marked
    /// to, the first time it is seen.
    func popup(seen: Set<String>) -> DailyMediaItem? {
        media.first { ($0.slot == .quote || $0.popup) && !seen.contains($0.id) && $0.imageURL != nil }
    }

    /// Today's pictures, for the phone's local day. Quietly nothing offline.
    func loadMedia(on date: Date = Date()) async {
        await mediaState.load(day: DayKey.make(from: date, timeZone: .autoupdatingCurrent)) { day in
            try await mediaService.dailyMedia(day: day)
        }
    }

    /// The day's hadith: pool `today`'s narration for the day when it has
    /// one this reader can be shown. Otherwise, as before the pool, one of
    /// the narrations the topics cite, preferring one short enough for the
    /// card and with a translation in the reading language.
    private func loadHadith(on date: Date, request: Int) async {
        guard let repository = hadithRepository else { return }
        let urduReader = readsUrdu
        let pooled = await TodayDailyItems.pooledHadith(on: date, urdu: urduReader, pools: pools, repository: repository)
        guard request == loads, urduReader == readsUrdu else { return }
        if let pooled {
            hadith = HadithOfTheDay(
                id: pooled.id, book: pooled.book, number: pooled.number,
                arabic: pooled.arabic, translation: pooled.translation, translationIsUrdu: pooled.isUrdu
            )
            return
        }
        let refs = Array(Set(SeedBundle.topics().flatMap { $0.hadithRefs ?? [] })).sorted()
        guard !refs.isEmpty else { return }
        let start = DailySelector.index(count: refs.count, for: date, stream: .hadith)
        let window = (0..<12).map { refs[(start + $0) % refs.count] }
        let entries = (try? await repository.entries(canonicalIDs: window)) ?? []
        let byID = Dictionary(entries.map { ($0.canonicalID, $0) }, uniquingKeysWith: { a, _ in a })
        func text(_ entry: HadithEntry) -> (String?, Bool) {
            let urdu = entry.textUrdu.flatMap { $0.isEmpty ? nil : $0 }
            let english = entry.textEnglish.flatMap { $0.isEmpty ? nil : $0 }
            return urduReader ? (urdu, urdu != nil) : (english ?? urdu, false)
        }
        let ordered = window.compactMap { byID[$0] }
        let chosen = ordered.first { entry in
            let (translation, isUrdu) = text(entry)
            return (translation?.count ?? .max) <= 700 && (!urduReader || isUrdu)
        } ?? (urduReader ? ordered.first { $0.textUrdu?.isEmpty == false } : nil) ?? ordered.first
        guard let chosen else { return }
        let books = (try? await repository.books()) ?? []
        let (translation, isUrdu) = text(chosen)
        guard request == loads, urduReader == readsUrdu else { return }
        hadith = HadithOfTheDay(
            id: chosen.canonicalID, book: books.first { $0.id == chosen.bookID }, number: chosen.displayNumber,
            arabic: chosen.textArabic, translation: translation, translationIsUrdu: isUrdu
        )
    }

    var language: AppLanguage { appState.settings.language }

    /// True when content should be in Urdu, including the "System" setting
    /// on a phone set to Urdu.
    var readsUrdu: Bool { language.contentLanguageCode == "ur" }

    /// Chooses the day's cards and reads what each shows.
    ///
    /// The day's ayah is `TodayDailyItems.ayah(on:)`'s one answer, which the
    /// card, the tafsir sheet, the bayan on the verses and the share card
    /// all follow from here, and the widgets ask for themselves. The page
    /// shows its cards once that ayah is known.
    func loadDay(on date: Date = Date()) async {
        loads += 1
        let request = loads
        pools = poolsInUse()
        let urdu = readsUrdu
        chooseBundledCards(on: date)
        let chosen = await TodayDailyItems.ayah(on: date, urdu: urdu, pools: pools, repository: quranRepository)
        // A later load began meanwhile, or the language changed: that
        // load's answer stands.
        guard request == loads, urdu == readsUrdu else { return }
        if chosen != ayah {
            ayah = chosen
            silsilaAyah = nil
        }
        isLoaded = true
        await loadSilsilaAyah()
        guard request == loads else { return }
        await loadHadith(on: date, request: request)
    }

    /// The cards chosen without the database: the dua, the Name and the
    /// zikr from their bundled lists, as always, and the day's saying. The
    /// ayah and the narration follow in `loadDay`.
    private func chooseBundledCards(on date: Date) {
        silsilaAyah = nil
        hadith = nil
        let duas = SeedBundle.duas()
        let names = SeedBundle.namesOfAllah()

        dua = DailySelector.pick(duas, for: date, stream: .dua)
        let nameNumber = DailySelector.nameNumber(for: date)
        name = names.first { $0.id == nameNumber } ?? names.first
        aqwal = TodayDailyItems.saying(on: date, urdu: readsUrdu, pools: pools)
        dhikr = DailySelector.pick(DailyDhikr.all, for: date, stream: .dhikr)
        loadedDay = DailySelector.epochDay(for: date)
    }

    /// Chooses the day's cards again once the phone's local day has moved on:
    /// past midnight where the phone is, or into another time zone. The tab
    /// stays alive in memory, so this is what makes the cards change daily.
    func refreshIfNewDay(_ date: Date = Date()) async {
        guard DailySelector.epochDay(for: date) != loadedDay else { return }
        await loadDay(on: date)
        await loadMedia(on: date)
    }

    /// Back in the app: a new day's cards; or, on the same day, the cards
    /// of a newer copy of pool `today` than the one they were chosen from.
    /// A copy that arrives while Today is being read changes nothing until
    /// then.
    func refreshOnReturn(_ date: Date = Date()) async {
        guard DailySelector.epochDay(for: date) == loadedDay else {
            await refreshIfNewDay(date)
            return
        }
        guard poolsInUse().pool(TodayDailyItems.poolID) != pools.pool(TodayDailyItems.poolID) else { return }
        await loadDay(on: date)
    }

    /// Reads the day's ayah as the reader shows it: the mushaf's Arabic and
    /// the Silsila's own translation from the Quran database, in place of
    /// the copy the day's ayah carries.
    private func loadSilsilaAyah() async {
        guard let ayah, let repository = quranRepository else { return }
        let language = appState.settings.language.contentLanguageCode
        let range = ayah.ayahStart...max(ayah.ayahStart, ayah.ayahEnd)

        let surah = (try? await repository.allSurahs())?.first { $0.id == ayah.surah }
        let mushaf = ((try? await repository.ayahs(inSurah: ayah.surah)) ?? [])
            .filter { range.contains($0.ayahNumber) }
            .sorted { $0.ayahNumber < $1.ayahNumber }
        let arabic = mushaf.isEmpty ? ayah.arabic : mushaf.map(\.textArabic).joined(separator: " ")

        let rows = ((try? await repository.translations(editionID: "akram-ut-tarajum-\(language)", surahNumber: ayah.surah)) ?? [])
            .filter { range.contains($0.ayahNumber) }
            .sorted { $0.ayahNumber < $1.ayahNumber }
        let translation = rows.isEmpty ? nil : rows.map { row in
            range.count > 1 ? "\(row.text) (\(row.ayahNumber))" : row.text
        }.joined(separator: " ")

        let name = (language == "ur" ? surah?.nameArabic : surah?.nameTransliterated) ?? ""
        let verses = range.count > 1 ? "\(range.lowerBound)-\(range.upperBound)" : "\(range.lowerBound)"
        let reference = range.count > 1
            ? String(localized: "Surah \(name) (\(ayah.surah)), Ayat \(verses)")
            : String(localized: "Surah \(name) (\(ayah.surah)), Ayah \(verses)")

        // A short, verbatim opening of the commentary, labelled with its
        // work: the Silsila's Akram-ut-Tafaseer in Urdu, Asrar-at-Tanzil in
        // English. Never summarised or rewritten.
        let tafsirEdition = language == "ur" ? "akram-ut-tafaseer-ur" : "asrar-at-tanzil-en"
        let tafsirRows = (try? await repository.tafsir(editionID: tafsirEdition, surahNumber: ayah.surah)) ?? []
        let entry = tafsirRows.first { $0.ayahStart <= range.lowerBound && range.lowerBound <= $0.ayahEnd }
        let excerpt = entry.flatMap { Self.commentaryOpening($0.text) }
        let tafsirTitle = language == "ur"
            ? QuranContentMode.akramTafaseer.localizedTitle
            : QuranContentMode.asrarTanzil.localizedTitle

        // Still the day's ayah, in the language it was read in.
        guard language == appState.settings.language.contentLanguageCode, self.ayah == ayah else { return }
        silsilaAyah = SilsilaAyah(
            arabic: arabic,
            translation: translation ?? ayah.translation(for: language == "ur" ? .urdu : .english),
            translationEdition: QuranContentMode.tarajum.localizedTitle,
            reference: reference,
            surahNameArabic: surah?.nameArabic ?? "",
            tafsirExcerpt: excerpt,
            tafsirTitle: excerpt == nil ? nil : tafsirTitle,
            isUrdu: language == "ur",
            bayan: AyahBayanLinkProvider.shared.links(surah: ayah.surah, ayah: range.lowerBound).first
        )
    }

    /// The first paragraph of prose in a tafsir entry, cut at a sentence
    /// near 320 characters. Skips the section's opening Arabic and numbered
    /// translation, which the card already shows.
    static func commentaryOpening(_ text: String) -> String? {
        let harakat = CharacterSet(charactersIn: "\u{064B}\u{064C}\u{064D}\u{064E}\u{064F}\u{0650}\u{0651}\u{0652}\u{0670}")
        for paragraph in text.components(separatedBy: "\n") {
            let line = paragraph.trimmingCharacters(in: .whitespaces)
            guard line.count >= 80, !line.contains("\u{FD3F}") else { continue }
            let marks = line.unicodeScalars.filter { harakat.contains($0) }.count
            guard Double(marks) < Double(line.count) * 0.05 else { continue }
            guard line.count > 340 else { return line }
            let head = String(line.prefix(340))
            if let stop = head.lastIndex(where: { "۔.!?؟".contains($0) }), head.distance(from: head.startIndex, to: stop) > 120 {
                return String(head[...stop])
            }
            return head + "…"
        }
        return nil
    }


    // MARK: - Display helpers

    func ayahTranslation() -> String? { ayah?.translation(for: language) }

    func duaTranslation() -> String? {
        guard let dua else { return nil }
        return DailyNoorText.translation(urdu: dua.translationUrdu, english: dua.translationEnglish, readsUrdu: readsUrdu)
    }

    func nameMeaning() -> String? {
        guard let name else { return nil }
        if readsUrdu, let ur = name.meaningUrdu, !ur.isEmpty { return ur }
        return DailyNoorText.localized(name.meaningEnglish, urdu: readsUrdu)
    }

    // MARK: - Share content

    func ayahShare() -> ShareableContent? {
        guard let ayah else { return nil }
        if let silsila = silsilaAyah {
            return ShareableContent(badge: String(localized: "Ayah of the Day"), arabic: silsila.arabic,
                                    translation: silsila.translation,
                                    attribution: "\(silsila.reference) · \(silsila.translationEdition)", isQuran: true)
        }
        return ShareableContent(badge: String(localized: "Ayah of the Day"), arabic: ayah.arabic,
                                translation: ayahTranslation(), attribution: ayah.reference, isQuran: true)
    }

    func aqwalShare() -> ShareableContent? {
        // Words published for the day are the saying the card shows.
        if let published = picture(for: .aqwal), published.imageURL == nil, let words = published.words {
            return ShareableContent(badge: String(localized: "Aqwal-e-Sheikh"), arabic: nil, translation: words, attribution: "")
        }
        guard let aqwal else { return nil }
        return ShareableContent(badge: String(localized: "Aqwal-e-Sheikh"), arabic: nil,
                                translation: aqwal.text, attribution: aqwal.attribution)
    }
}

/// A short daily dhikr with an authentic reference and a suggested count.
struct DailyDhikr: Codable, Sendable, Identifiable, Equatable {
    var id: String
    var arabic: String
    var transliteration: String
    var meaning: String
    var count: Int
    var source: String

    /// Bundled in code (small, factual, well-known adhkar with references).
    static let all: [DailyDhikr] = [
        DailyDhikr(id: "subhanallah", arabic: "سُبْحَانَ اللهِ", transliteration: "SubhanAllah",
                   meaning: "Glory be to Allah", count: 33, source: "Sahih al-Bukhari 843"),
        DailyDhikr(id: "alhamdulillah", arabic: "الْحَمْدُ لِلّٰهِ", transliteration: "Alhamdulillah",
                   meaning: "All praise is for Allah", count: 33, source: "Sahih al-Bukhari 843"),
        DailyDhikr(id: "allahuakbar", arabic: "اللهُ أَكْبَرُ", transliteration: "Allahu Akbar",
                   meaning: "Allah is the Greatest", count: 34, source: "Sahih al-Bukhari 843"),
        DailyDhikr(id: "subhanallah-bihamdihi", arabic: "سُبْحَانَ اللهِ وَبِحَمْدِهِ",
                   transliteration: "SubhanAllahi wa bihamdihi", meaning: "Glory and praise be to Allah",
                   count: 100, source: "Sahih al-Bukhari 6405"),
        DailyDhikr(id: "istighfar", arabic: "أَسْتَغْفِرُ اللهَ وَأَتُوبُ إِلَيْهِ",
                   transliteration: "Astaghfirullaha wa atubu ilayh",
                   meaning: "I seek Allah's forgiveness and turn to Him", count: 100, source: "Sahih Muslim 2702"),
        DailyDhikr(id: "tahlil", arabic: "لَا إِلَٰهَ إِلَّا اللهُ",
                   transliteration: "La ilaha illa-Llah", meaning: "There is no god but Allah",
                   count: 100, source: "Sahih al-Bukhari 6403"),
        DailyDhikr(id: "salawat", arabic: "اللهُمَّ صَلِّ عَلَىٰ مُحَمَّدٍ",
                   transliteration: "Allahumma salli 'ala Muhammad",
                   meaning: "O Allah, send blessings upon Muhammad ﷺ", count: 100, source: "Sahih Muslim 408"),
    ]
}

@Observable
@MainActor
final class TodayMediaState {
    private(set) var items: [DailyMediaItem] = []
    private(set) var failed = false
    private(set) var loading = false
    private var day: String?
    private var generation = 0

    func load(day requestDay: String, loader: (String) async throws -> [DailyMediaItem]) async {
        generation += 1
        let request = generation
        if day != requestDay { items = [] }
        day = requestDay
        failed = false
        loading = true
        defer { if generation == request { loading = false } }
        do {
            let loaded = try await loader(requestDay)
            try Task.checkCancellation()
            guard generation == request else { return }
            items = loaded
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, generation == request else { return }
            failed = true
        }
    }
}
