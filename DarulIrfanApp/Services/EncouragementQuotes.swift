import Foundation

// The ayah or narration a check-in or a word of appreciation carries.
//
// They are kept as the Markaz's pools are (`ContentPoolsService`): lists of
// references, never of words. An ayah is shown in the Silsila's
// Akram-ut-Tarajum and a narration in its collection's own text, both read
// from the app's own database, so a text the Markaz has corrected is
// corrected here as well. This build bundles four pools (`notices.json`, the
// shape of the pools feed). A pool of the same id in the Markaz's feed is
// read first, so the Markaz can change the choice with no build; where that
// pool gives a reader nothing, the bundled one still does, so that a notice
// does not go without its quotation.
//
// A notice shows the words in the reading language and their reference. It
// shows no Arabic: a notice cannot set the mushaf's face, and the reader the
// notice opens can.

/// What a notice quotes.
struct EncouragementQuote: Equatable, Sendable {
    /// The words in the reading language.
    var text: String
    /// "Qur'an 2:238", or the collection's name and the narration's number.
    var reference: String
    /// Where the app shows it in full ("quran/2/238"); nil for a narration.
    var path: String?
}

enum EncouragementQuotes {
    /// The pools this build bundles; empty without the file, or with one
    /// that cannot be read.
    static let bundled: ContentPoolsDocument = {
        guard let url = SeedBundle.url(forFile: "notices"),
              let data = try? Data(contentsOf: url),
              let answer = ContentPoolsAnswer.read(data),
              case .whole(let document) = answer else { return .empty }
        return document
    }()

    /// The words as a notice sets them: the reference on a line of its own
    /// (its numbers kept together in right-to-left text), then the quote.
    /// The reference comes first so that a notice cut short on a locked
    /// screen still says whose words they are.
    static func body(_ quote: EncouragementQuote?) -> String {
        guard let quote else { return "" }
        return ZikrPoolRules.isolatingNumbers(quote.reference) + "\n" + quote.text
    }
}

/// Finds a notice's quote in the app's own text. From the notice's turn it
/// goes forward through the pool, wrapping, to the first ayah or narration
/// that can be shown to this reader: it resolves, has the reading language,
/// and is short enough for a notice. A saying is passed over: the notices
/// quote the Qur'an and the Hadith.
struct EncouragementQuoteResolver: Sendable {
    let quranRepository: any QuranRepositoryProtocol
    let hadithRepository: any HadithRepositoryProtocol

    /// The quote of pool `id` at `turn`: from the Markaz's own pool of that
    /// id when it gives this reader one, otherwise from the bundled pool.
    func quote(
        pool id: String, turn: Int, urdu: Bool, markaz: ContentPoolsDocument, bundled: ContentPoolsDocument
    ) async -> EncouragementQuote? {
        if let live = await quote(in: markaz.pool(id), turn: turn, urdu: urdu) { return live }
        return await quote(in: bundled.pool(id), turn: turn, urdu: urdu)
    }

    func quote(in pool: ContentPool?, turn: Int, urdu: Bool) async -> EncouragementQuote? {
        guard let pool else { return nil }
        let items = pool.items.filter { $0.kind != .saying }
        for item in ContentPoolDay.order(items, day: turn) {
            let found: EncouragementQuote?
            switch item.content {
            case .ayah:
                found = await ayah(item, urdu: urdu)
            case .hadith(let ref):
                found = await narration(ref, urdu: urdu)
            case .saying:
                found = nil
            }
            if let found, found.text.count <= EncouragementRules.longestQuote { return found }
        }
        return nil
    }

    /// Akram-ut-Tarajum in the reading language, as Today sets a run: each
    /// ayah of a run followed by its number, one ayah by itself.
    private func ayah(_ item: ContentPoolItem, urdu: Bool) async -> EncouragementQuote? {
        guard let found = await ZikrPoolResolver.ayah(in: [item], day: 0, urdu: urdu, repository: quranRepository)
        else { return nil }
        let text = ZikrPoolRules.translation(of: found, first: found.translations.count)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return EncouragementQuote(
            text: text,
            reference: found.reference,
            path: "quran/\(found.surah)/\(found.from)"
        )
    }

    /// The narration's own text: its English, or its Urdu without the chain
    /// of narrators where the collection keeps the two apart.
    private func narration(_ ref: String, urdu: Bool) async -> EncouragementQuote? {
        guard let entry = (try? await hadithRepository.entries(canonicalIDs: [ref]))?.first,
              let book = (try? await hadithRepository.books())?.first(where: { $0.id == entry.bookID }) else {
            return nil
        }
        let words = urdu ? (Self.given(entry.urduText) ?? Self.given(entry.textUrdu)) : Self.given(entry.textEnglish)
        guard let words else { return nil }
        return EncouragementQuote(
            text: words,
            reference: "\(urdu ? book.titleUrdu : book.titleEnglish) \(entry.displayNumber)",
            path: nil
        )
    }

    private static func given(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
