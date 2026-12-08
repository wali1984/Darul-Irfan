import Foundation
import Observation

// The Markaz writes articles in its console and publishes them on the
// platform (`GET /v1/content/articles`; the contract is
// pw/ARTICLES_FEED_CONTRACT.md). An article has a title and a text in
// English, in Urdu, or in both, and may have a summary line, a byline and one
// picture. The words are the Markaz's and are shown as they came.
//
// The app asks where it asks for a newer build, keeps the last whole answer
// as one file on the device and bundles none. Until a first article has been
// published, Updates > Articles lists the website's articles as before; from
// then on the Markaz's list stands in their place.

// MARK: - An article

/// One part of an article's text, in the order it was written.
struct MarkazArticleBlock: Sendable, Equatable {
    /// The kinds this build draws. A kind it does not know is a paragraph.
    enum Kind: String, Sendable, Equatable {
        case heading
        case paragraph
        case quote
    }

    var kind: Kind
    /// The part's words. A line break inside is kept: lines of verse.
    var text: String
}

/// An article's words in one language.
struct MarkazArticleText: Sendable, Equatable {
    var title: String
    /// The staff's own summary line; never made by the platform or the app.
    var excerpt: String? = nil
    var byline: String? = nil
    var blocks: [MarkazArticleBlock]

    /// What stands under the title in a list: the summary line when the
    /// staff wrote one, otherwise how the text itself begins.
    func opening(limit: Int = MarkazArticleWords.openingLength) -> String {
        if let excerpt { return excerpt }
        let first = blocks.first { $0.kind == .paragraph } ?? blocks.first { $0.kind == .quote }
        return MarkazArticleWords.opening(of: first?.text ?? "", limit: limit)
    }
}

/// An article's picture. Its size comes with it, so a row can keep the
/// picture's place before the file arrives.
struct MarkazArticlePicture: Sendable, Equatable {
    var url: URL
    var width: Int
    var height: Int

    /// Width over height, kept between a tall and a wide limit so that one
    /// unusual picture does not take the whole screen or shrink to a line.
    var shownAspectRatio: Double {
        guard width > 0, height > 0 else { return Self.widest }
        return min(Self.widest, max(Self.tallest, Double(width) / Double(height)))
    }

    static let tallest = 0.8
    static let widest = 2.4
}

struct MarkazArticle: Sendable, Equatable, Identifiable {
    var id: String
    /// The first publication: the article's place in the list. It never moves.
    var publishedAt: Date
    /// When the copy now out was published.
    var updatedAt: Date? = nil
    var english: MarkazArticleText? = nil
    var urdu: MarkazArticleText? = nil
    var picture: MarkazArticlePicture? = nil
    /// Where the article came from. Kept with it and not shown, as an
    /// update's own address is not.
    var source: URL? = nil

    /// The article's words in the reader's language; nil when it was not
    /// written in it.
    func text(urdu: Bool) -> MarkazArticleText? {
        urdu ? self.urdu : english
    }
}

/// The Markaz's articles, as one whole answer of the feed gave them: every
/// article now published, newest first.
struct MarkazArticlesDocument: Sendable, Equatable {
    var revision: Int
    var articles: [MarkazArticle]

    /// What a device holds before any answer.
    static let empty = MarkazArticlesDocument(revision: 0, articles: [])

    /// Whether the Markaz's list stands in Updates > Articles: from the
    /// first answer with a revision above 0 on, even when it lists nothing.
    var standsIn: Bool { revision > 0 }

    /// The articles written in the reader's language, in the feed's order.
    func articles(urdu: Bool) -> [MarkazArticle] {
        articles.filter { $0.text(urdu: urdu) != nil }
    }
}

// MARK: - Words

enum MarkazArticleWords {
    /// How much of a text stands under its title in a list.
    static let openingLength = 140

    /// How `text` begins, on one line: whole when it fits in `limit`
    /// characters, otherwise cut before the word that would pass it, with an
    /// ellipsis. No word is cut, unless the first alone is longer.
    static func opening(of text: String, limit: Int) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard limit > 0, line.count > limit else { return line }
        let head = line.prefix(limit)
        // The character after the head tells whether the head ends a word.
        let next = line[head.endIndex]
        let whole: Substring
        if next == " " {
            whole = head
        } else if let space = head.lastIndex(of: " ") {
            whole = head[..<space]
        } else {
            whole = head
        }
        return String(whole) + "…"
    }
}

// MARK: - Reading an answer

/// What the feed answered.
enum MarkazArticlesAnswer: Sendable, Equatable {
    /// The platform holds the revision asked from: what is held stays.
    case unchanged
    /// Nothing has been published yet (revision 0): what is held stays.
    case nothingYet
    /// Every article now published.
    case whole(MarkazArticlesDocument)

    /// Reads an answer of the feed. Nil when it cannot be taken: it does not
    /// parse, or it is a whole answer without a `revision` that is a whole
    /// number, or without its `articles`.
    ///
    /// Inside a whole answer the reading is lenient. An article that lacks
    /// what an article needs (an id, a readable `publishedAt`, a title and a
    /// text in one language at least) is dropped by itself and the rest
    /// stands. A language is whole or absent: a title without its text, or a
    /// text without its title, is not that language's. A part of a kind this
    /// build does not know is a paragraph, and fields it does not know are
    /// passed over.
    static func read(_ data: Data) -> MarkazArticlesAnswer? {
        guard let answer = try? JSONDecoder().decode(ReadAnswer.self, from: data) else { return nil }
        if answer.unchanged { return .unchanged }
        guard let revision = answer.revision, revision >= 0, let articles = answer.articles else { return nil }
        guard revision > 0 else { return .nothingYet }
        return .whole(MarkazArticlesDocument(revision: revision, articles: articles))
    }
}

/// The answer's own fields, each read by itself.
private struct ReadAnswer: Decodable {
    let revision: Int?
    let unchanged: Bool
    let articles: [MarkazArticle]?

    private enum Keys: String, CodingKey {
        case revision, unchanged, articles
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        revision = try? container.decode(Int.self, forKey: .revision)
        unchanged = (try? container.decode(Bool.self, forKey: .unchanged)) ?? false
        let read = try? container.decode([ReadArticle].self, forKey: .articles)
        articles = read.map { list in list.compactMap(\.article) }
    }
}

/// The two languages an article may be written in.
private enum ReadLanguage: String, CodingKey {
    case en, ur
}

/// One element of `articles`. Reading it never fails the list it is in: an
/// article that cannot be read is nil.
private struct ReadArticle: Decodable {
    let article: MarkazArticle?

    private enum Keys: String, CodingKey {
        case id, publishedAt, updatedAt, title, excerpt, byline, body, picture, source
    }

    init(from decoder: Decoder) throws {
        guard let container = try? decoder.container(keyedBy: Keys.self),
              let id = ReadWords.given(try? container.decode(String.self, forKey: .id)),
              let publishedAt = ReadWords.date(try? container.decode(String.self, forKey: .publishedAt)) else {
            article = nil
            return
        }
        let titles = try? container.nestedContainer(keyedBy: ReadLanguage.self, forKey: .title)
        let excerpts = try? container.nestedContainer(keyedBy: ReadLanguage.self, forKey: .excerpt)
        let bylines = try? container.nestedContainer(keyedBy: ReadLanguage.self, forKey: .byline)
        let bodies = try? container.nestedContainer(keyedBy: ReadLanguage.self, forKey: .body)

        func text(_ language: ReadLanguage) -> MarkazArticleText? {
            guard let title = ReadWords.given(try? titles?.decode(String.self, forKey: language)) else { return nil }
            let parts = (try? bodies?.decode([ReadBlock].self, forKey: language)) ?? []
            let blocks = parts.compactMap(\.block)
            guard !blocks.isEmpty else { return nil }
            return MarkazArticleText(
                title: title,
                excerpt: ReadWords.given(try? excerpts?.decode(String.self, forKey: language)),
                byline: ReadWords.given(try? bylines?.decode(String.self, forKey: language)),
                blocks: blocks
            )
        }

        let english = text(.en)
        let urdu = text(.ur)
        guard english != nil || urdu != nil else {
            article = nil
            return
        }
        article = MarkazArticle(
            id: id,
            publishedAt: publishedAt,
            updatedAt: ReadWords.date(try? container.decode(String.self, forKey: .updatedAt)),
            english: english,
            urdu: urdu,
            picture: (try? container.decode(ReadPicture.self, forKey: .picture))?.picture,
            source: ReadWords.secureAddress(try? container.decode(String.self, forKey: .source))
        )
    }
}

/// One part of a text. Reading it never fails the text it is in: a part
/// without words is nil.
private struct ReadBlock: Decodable {
    let block: MarkazArticleBlock?

    private enum Keys: String, CodingKey {
        case kind, text
    }

    init(from decoder: Decoder) throws {
        guard let container = try? decoder.container(keyedBy: Keys.self),
              let text = ReadWords.given(try? container.decode(String.self, forKey: .text)) else {
            block = nil
            return
        }
        let name = (try? container.decode(String.self, forKey: .kind)) ?? ""
        block = MarkazArticleBlock(kind: MarkazArticleBlock.Kind(rawValue: name) ?? .paragraph, text: text)
    }
}

/// An article's picture as the feed names it. One that lacks a secure
/// address or its size is no picture: the article stands without it.
private struct ReadPicture: Decodable {
    let picture: MarkazArticlePicture?

    private enum Keys: String, CodingKey {
        case url, width, height
    }

    init(from decoder: Decoder) throws {
        guard let container = try? decoder.container(keyedBy: Keys.self),
              let url = ReadWords.secureAddress(try? container.decode(String.self, forKey: .url)),
              let width = try? container.decode(Int.self, forKey: .width),
              let height = try? container.decode(Int.self, forKey: .height),
              width > 0, height > 0 else {
            picture = nil
            return
        }
        picture = MarkazArticlePicture(url: url, width: width, height: height)
    }
}

private enum ReadWords {
    /// `text` without the space around it; nil when nothing is left.
    static func given(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// A moment as the feed writes it ("2026-12-09T10:15:00Z"), with or
    /// without parts of a second.
    static func date(_ text: String?) -> Date? {
        guard let text = given(text) else { return nil }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        let fine = ISO8601DateFormatter()
        fine.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fine.date(from: text)
    }

    /// A complete https address; nil for anything else.
    static func secureAddress(_ text: String?) -> URL? {
        guard let text = given(text), let url = URL(string: text),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty else { return nil }
        return url
    }
}

// MARK: - The feed

/// Asks the feed for the articles, saying which revision is held. The
/// answer's bytes, or nil when the request failed.
typealias MarkazArticlesFetch = @Sendable (_ since: Int) async -> Data?

enum MarkazArticlesFeed {
    static func address(since: Int, baseURL: URL = OfficialPlatformConfiguration.baseURL) -> URL? {
        let endpoint = baseURL.appendingPathComponent("v1/content/articles")
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "since", value: String(since))]
        return components?.url
    }

    /// The platform's answer as it came, or nil when it could not be had (a
    /// platform that does not have the feed yet answers 404).
    static func answer(since: Int) async -> Data? {
        guard let url = address(since: since) else { return nil }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return result.0
    }
}

// MARK: - The store

/// Where the articles are on the device: the last whole answer of the feed,
/// kept as it came in one file outside the content database (a seed import
/// must not lose it). No build bundles a copy.
///
/// The answer is kept as it came, so a field this build passes over is still
/// there for a later build that knows it.
struct MarkazArticlesStore: Sendable {
    /// The file the last whole answer is kept in.
    let fileURL: URL

    /// The device's own store.
    static let live = MarkazArticlesStore(fileURL: defaultFileURL)

    static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("MarkazArticles", isDirectory: true)
            .appendingPathComponent("articles.json")
    }

    /// The last whole answer kept; empty when none is.
    func held() -> MarkazArticlesDocument {
        guard let data = try? Data(contentsOf: fileURL), let answer = MarkazArticlesAnswer.read(data),
              case .whole(let document) = answer else { return .empty }
        return document
    }

    /// Replaces the held copy with `answer`, whole or not at all.
    func keep(_ answer: Data) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try answer.write(to: fileURL, options: .atomic)
    }
}

// MARK: - The check

/// How a check of the feed ended.
enum MarkazArticlesOutcome: Sendable, Equatable {
    /// A whole answer was taken: it is the held copy now.
    case kept
    /// The platform holds the revision held here, or has published nothing.
    case unchanged
    /// The request failed, or its answer could not be taken or kept: what
    /// is held stays, and the next check asks again.
    case failed
    /// Another check was under way.
    case alreadyChecking
}

/// Asks the platform for the articles and keeps a whole answer. One check at
/// a time; it runs whenever the release is checked (at launch, on return to
/// the front, and every five minutes in front), beside the pools' check.
///
/// It sends the revision of the held copy (0 with none). `unchanged`, an
/// answer that nothing is published yet, and any failure keep what is held.
/// A whole answer replaces the held copy even when its revision is lower:
/// the platform's records were restored.
actor MarkazArticlesService {
    private let store: MarkazArticlesStore
    private let fetch: MarkazArticlesFetch
    private let changed: (@Sendable (MarkazArticlesDocument) async -> Void)?
    private var isChecking = false

    /// - Parameters:
    ///   - fetch: the feed's answer; the platform's own by default.
    ///   - changed: called with the held copy after a whole answer was kept,
    ///     for what lists the articles.
    init(
        store: MarkazArticlesStore = .live,
        fetch: @escaping MarkazArticlesFetch = { since in
            await MarkazArticlesFeed.answer(since: since)
        },
        changed: (@Sendable (MarkazArticlesDocument) async -> Void)? = nil
    ) {
        self.store = store
        self.fetch = fetch
        self.changed = changed
    }

    @discardableResult
    func check() async -> MarkazArticlesOutcome {
        guard !isChecking else { return .alreadyChecking }
        isChecking = true
        defer { isChecking = false }

        let since = store.held().revision
        guard let data = await fetch(since), let answer = MarkazArticlesAnswer.read(data) else { return .failed }
        guard case .whole = answer else { return .unchanged }
        do {
            try store.keep(data)
        } catch {
            AppLog.content("Articles not kept, will ask again: \(error)")
            return .failed
        }
        if let changed {
            await changed(store.held())
        }
        return .kept
    }
}

// MARK: - The held copy, for the screens

/// The Markaz's articles as held, for Updates. Read from the device when
/// first asked for, and replaced when a check of the feed keeps a new answer.
@Observable
@MainActor
final class MarkazArticlesLibrary {
    static let shared = MarkazArticlesLibrary()

    private(set) var document = MarkazArticlesDocument.empty
    /// A list set for a test run stays: no answer of the feed replaces it.
    private var isFixed = false

    init(store: MarkazArticlesStore = .live) {
        #if DEBUG
        if let sample = MarkazArticlesFixture.document() {
            document = sample
            isFixed = true
            return
        }
        #endif
        document = store.held()
    }

    init(document: MarkazArticlesDocument) {
        self.document = document
    }

    func use(_ document: MarkazArticlesDocument) {
        guard !isFixed, document != self.document else { return }
        self.document = document
    }
}
