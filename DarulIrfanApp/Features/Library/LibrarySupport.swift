import Foundation
import SwiftUI

/// A work's name on its cards and over its readers: by the interface's
/// language, with the other language's name as a quiet second line. The rule
/// and the words are the same on every platform.
struct WorkTitle: Equatable, Sendable {
    let text: String
    /// `text` is the Urdu name.
    let isUrdu: Bool
    /// The other language's name, where there is another.
    let second: String?

    init(_ item: ContentItem, urduInterface: Bool) {
        let english = item.title
        guard let urdu = item.urduTitle else {
            (text, isUrdu, second) = (english, false, nil)
            return
        }
        // The one name there is: an Urdu article's English field holds it too.
        if english == urdu || english.isEmpty {
            (text, isUrdu, second) = (urdu, true, nil)
        } else if urduInterface {
            (text, isUrdu, second) = (urdu, true, english)
        } else {
            (text, isUrdu, second) = (english, false, urdu)
        }
    }

    private static let tafseer = try? NSRegularExpression(pattern: #"^tafaseer-parah-(\d+)(?:-part-(\d+))?$"#)
    private static let tarajum = try? NSRegularExpression(
        pattern: #"tarajum.*parah-?(\d+)(?:-to-(\d+))?"#,
        options: [.caseInsensitive]
    )
    private static let asrar = try? NSRegularExpression(pattern: #"^asrar-(\d+)-(en|ur)$"#)

    /// A work's Urdu name; nil where it has none. Volumes that share one are
    /// told apart in Western digits: by their parah, and an Asrar-at-Tanzil
    /// volume by its surah.
    static func urdu(id: String, name: String?) -> String? {
        guard let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if let found = groups(tafseer, in: id) {
            let parah = found[0]
            let part = found[1]
            let half = !part.isEmpty || parah == "30" ? " (حصہ \(part.isEmpty ? "1" : part))" : ""
            return "\(name) — پارہ \(parah)\(half)"
        }
        if let found = groups(tarajum, in: id), let first = Int(found[0]) {
            let through = Int(found[1]).map { " تا \($0)" } ?? ""
            return "\(name) — پارہ \(first)\(through)"
        }
        if let found = groups(asrar, in: id) {
            return "\(name) — سورۃ \(found[0])\(found[1] == "en" ? " (انگریزی)" : "")"
        }
        return name
    }

    /// The pattern's two groups, an empty one for a group not there.
    private static func groups(_ pattern: NSRegularExpression?, in text: String) -> [String]? {
        let whole = text as NSString
        guard let pattern,
              let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: whole.length)) else { return nil }
        return (1..<match.numberOfRanges).map { group in
            let range = match.range(at: group)
            return range.location == NSNotFound ? "" : whole.substring(with: range)
        }
    }
}

extension ContentItem {
    /// The Urdu name with its volume's number (`WorkTitle.urdu`).
    var urduTitle: String? { WorkTitle.urdu(id: id, name: titleUrdu) }
}

struct LibraryFavoriteButton: View {
    let isFavorite: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(DIColor.actionForeground)
                .frame(width: 48, height: 48)
                .background(LinearGradient(colors: [DIColor.surface,
                    isFavorite ? DIColor.accent.opacity(0.28) : DIColor.sandstone],
                    startPoint: .top, endPoint: .bottom), in: Circle())
                .overlay(Circle().stroke(isFavorite ? DIColor.accent : DIColor.border, lineWidth: 1))
        }
        .buttonStyle(LibraryFavoritePressStyle())
        .accessibilityLabel(isFavorite ? Text("Remove from favorites") : Text("Add to favorites"))
        .accessibilityAddTraits(isFavorite ? .isSelected : [])
    }
}

private struct LibraryFavoritePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.78 : 1)
            .shadow(color: DIColor.primaryDeep.opacity(0.14), radius: configuration.isPressed ? 1 : 3, y: 2)
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

extension View {
    @MainActor
    func libraryFavoriteFailure(_ model: LibraryViewModel) -> some View {
        alert("Something went wrong", isPresented: Binding(
            get: { model.favoriteChangeFailed }, set: { model.favoriteChangeFailed = $0 }
        )) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Please try again in a moment.")
        }
    }
}

// Shared value types and small display helpers for the Library feature.
// Everything here is UI-support only; domain models live in Models/.

// MARK: - Navigation

/// Navigation destinations within the Library tab's NavigationStack.
enum LibraryRoute: Hashable {
    case category(ContentCategory)
    case item(id: String)
    case favorites
    case pdf(url: URL, title: String)
}

// MARK: - Category grouping

/// Display grouping of the library taxonomy for the Library home screen.
struct LibraryCategoryGroup: Identifiable, Sendable {
    let id: String
    /// Natural-English title, resolved through the String Catalog at display time.
    let title: String
    let systemImage: String
    let categories: [ContentCategory]

    static let groups: [LibraryCategoryGroup] = [
        LibraryCategoryGroup(
            id: "about",
            title: "About",
            systemImage: "info.circle",
            categories: [.aboutSilsila, .sheikhAbdulQadeerAwan, .sheikhMuhammadAkramAwan, .shajra]
        ),
        LibraryCategoryGroup(
            id: "quran",
            title: "Quran",
            systemImage: "book.closed",
            categories: [.quranTafsir, .quranTranslation]
        ),
        LibraryCategoryGroup(
            id: "teachings",
            title: "Teachings",
            systemImage: "text.book.closed",
            categories: [.tasawwuf, .tazkiyahNafs, .zikrAllah, .methodOfZikr, .baiat]
        ),
        LibraryCategoryGroup(
            id: "publications",
            title: "Publications",
            systemImage: "books.vertical",
            categories: [.books, .booklets, .articles, .sufiPoetry, .alMurshidMagazine, .trainingCourses, .importantDocuments]
        ),
        LibraryCategoryGroup(
            id: "news",
            title: "News",
            systemImage: "megaphone",
            categories: [.announcements, .pressReleases, .featureArticles, .aqwalESheikh]
        )
    ]

    /// The three categories surfaced as featured cards on the Library home.
    static let featuredCategories: Set<ContentCategory> = [
        .aboutSilsila, .sheikhAbdulQadeerAwan, .sheikhMuhammadAkramAwan
    ]
}

// MARK: - Books shelves

/// A shelf on the Read tab's Books: one library category, or two under one
/// name, with the word its count is given in. The Silsila's About pages and
/// its news are not shelves here: they live in Halqah and Discover › Updates.
struct LibraryShelf: Identifiable, Hashable, Sendable {
    /// The word a shelf's count is given in.
    enum CountNoun: String, Hashable, Sendable {
        case titles
        case issues
        case articles
        case collections
        case items
    }

    let id: String
    /// Natural-English name, resolved through the String Catalog at display time.
    let title: String
    let noun: CountNoun
    let systemImage: String
    /// A gold orb: the boards gild the magazine, the poetry and the tafsir.
    let isGold: Bool
    let categories: [ContentCategory]

    /// The category a list of this shelf is opened with.
    var primaryCategory: ContentCategory { categories.first ?? .books }

    /// The Silsila's publications, in the order the Books page shows them.
    static let publications: [LibraryShelf] = [
        LibraryShelf(id: "books", title: "Books", noun: .titles, systemImage: "books.vertical", isGold: false, categories: [.books]),
        LibraryShelf(id: "almurshid", title: "Al-Murshid Magazine", noun: .issues, systemImage: "magazine", isGold: true, categories: [.alMurshidMagazine]),
        LibraryShelf(id: "booklets", title: "Booklets", noun: .titles, systemImage: "book", isGold: false, categories: [.booklets]),
        LibraryShelf(id: "articles", title: "Articles", noun: .articles, systemImage: "doc.text", isGold: false, categories: [.articles]),
        LibraryShelf(id: "poetry", title: "Sufi Poetry", noun: .collections, systemImage: "text.quote", isGold: true, categories: [.sufiPoetry]),
        LibraryShelf(
            id: "courses",
            title: "Courses and documents",
            noun: .items,
            systemImage: "graduationcap",
            isGold: false,
            categories: [.trainingCourses, .importantDocuments]
        ),
    ]

    /// The Silsila's printed Qur'an volumes: its tafsir and its translation.
    static let quranVolumes: [LibraryShelf] = [
        LibraryShelf(id: "tafsir", title: "Quran Tafsir", noun: .items, systemImage: "text.book.closed", isGold: true, categories: [.quranTafsir]),
        LibraryShelf(id: "translation", title: "Quran Translation", noun: .items, systemImage: "character.book.closed", isGold: false, categories: [.quranTranslation]),
    ]
}

/// Where a shelf opens: its one item, its category's list, or a list of its
/// categories together.
enum LibraryShelfTarget: Equatable {
    case item(id: String)
    case category(ContentCategory)
    case shelf
}

/// The library's screens, for any stack that shows library rows: the Books
/// page and Read › Saved.
@MainActor
struct LibraryDestination: View {
    let route: LibraryRoute
    let dependencies: AppDependencies
    let appState: AppState
    let viewModel: LibraryViewModel

    @ViewBuilder
    var body: some View {
        switch route {
        case .category(let category):
            CategoryListView(category: category, viewModel: viewModel)
        case .item(let id):
            ContentItemDetailView(
                itemID: id,
                dependencies: dependencies,
                appState: appState,
                libraryViewModel: viewModel
            )
        case .favorites:
            FavoritesView(viewModel: viewModel)
        case .pdf(let url, let title):
            PDFViewerView(fileURL: url, title: title)
        }
    }
}

// MARK: - Display names

extension ContentType {
    /// Natural-English display name; wrap in LocalizedStringKey when shown as
    /// localizable text.
    var libraryDisplayName: String {
        switch self {
        case .article: return "Article"
        case .book: return "Book"
        case .booklet: return "Booklet"
        case .magazine: return "Magazine"
        case .document: return "Document"
        case .announcement: return "Announcement"
        case .pressRelease: return "Press Release"
        case .poetry: return "Poetry"
        case .page: return "Page"
        }
    }
}

extension ContentCategory {
    /// SF Symbol representing this category in lists.
    var librarySymbol: String {
        switch self {
        case .aboutSilsila: return "book.closed"
        case .sheikhAbdulQadeerAwan: return "person.crop.circle"
        case .sheikhMuhammadAkramAwan: return "person.crop.circle"
        case .shajra: return "arrow.triangle.branch"
        case .tasawwuf: return "sparkles"
        case .tazkiyahNafs: return "heart"
        case .zikrAllah: return "moon.stars"
        case .methodOfZikr: return "list.bullet.rectangle"
        case .baiat: return "checkmark.seal"
        case .articles: return "doc.text"
        case .books: return "books.vertical"
        case .booklets: return "book"
        case .sufiPoetry: return "text.quote"
        case .trainingCourses: return "graduationcap"
        case .importantDocuments: return "doc.on.doc"
        case .alMurshidMagazine: return "magazine"
        case .pressReleases: return "newspaper"
        case .announcements: return "megaphone"
        case .featureArticles: return "doc.richtext"
        case .aqwalESheikh: return "quote.bubble"
        case .quranTranslation: return "character.book.closed"
        case .quranTafsir: return "text.book.closed"
        }
    }
}

// MARK: - Premium accents & medallions

extension ContentType {
    /// SF Symbol for this item type, shown inside the item's gradient medallion.
    var libraryIcon: String {
        switch self {
        case .article: return "doc.text"
        case .book: return "book.closed"
        case .booklet: return "book"
        case .magazine: return "magazine"
        case .document: return "doc.on.doc"
        case .announcement: return "megaphone"
        case .pressRelease: return "newspaper"
        case .poetry: return "text.quote"
        case .page: return "doc.richtext"
        }
    }

    /// Books, booklets, and magazines are the collection's treasures — they take
    /// the gold treatment so they read as special alongside articles and notices.
    var isFeaturedPublication: Bool {
        switch self {
        case .book, .booklet, .magazine: return true
        default: return false
        }
    }

    /// Accent used for this type's pill badge and card glow.
    var libraryAccent: Color {
        isFeaturedPublication ? DIColor.accent : DIColor.primary
    }
}

extension ContentCategory {
    /// Publication-heavy sections (books, booklets, magazine, documents, courses,
    /// poetry) carry the gold accent so the reading collections feel special;
    /// teachings and about-pages keep the emerald brand tone.
    var isPublicationCategory: Bool {
        switch self {
        case .books, .booklets, .alMurshidMagazine, .importantDocuments, .trainingCourses, .sufiPoetry,
             .quranTranslation, .quranTafsir:
            return true
        default:
            return false
        }
    }

    /// Accent used for this category's medallion, badge, and card glow.
    var libraryAccent: Color {
        isPublicationCategory ? DIColor.accent : DIColor.primary
    }
}

/// A gradient-filled circular icon medallion — emerald for standard items,
/// gilded gold for the collection's featured publications. The living visual
/// anchor of every Library card.
struct LibraryMedallion: View {
    let systemImage: String
    var isSpecial: Bool = false
    var diameter: CGFloat = 46
    /// Slow breathing halo — used on the sparser home cards, off for long lists.
    var breathing: Bool = false

    var body: some View {
        let glowColor = (isSpecial ? DIColor.accent : DIColor.primary).opacity(0.55)
        let core = ZStack {
            Circle()
                .fill(isSpecial ? DIGradient.goldSheen : DIGradient.emerald)
            Image(systemName: systemImage)
                .font(.system(size: diameter * 0.42, weight: .semibold))
                .foregroundStyle(isSpecial ? DIColor.primaryDeep : DIColor.onPrimary)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)

        return Group {
            if breathing {
                core.diBreathingGlow(color: glowColor, maxRadius: 7)
            } else {
                core
            }
        }
    }
}

/// Display names for the BCP-47 language codes used by content items.
enum LibraryLanguage {
    static func displayName(forCode code: String) -> String {
        switch code.lowercased() {
        case "en": return "English"
        case "ur": return "Urdu"
        case "ar": return "Arabic"
        case "pa": return "Punjabi"
        case "zh": return "Chinese"
        default: return code.uppercased()
        }
    }
}

// MARK: - File names

enum LibraryFileName {
    /// Human-readable file name derived from a remote URL string.
    static func displayName(from urlString: String) -> String {
        guard let url = URL(string: urlString) else { return urlString }
        let raw = url.lastPathComponent
        let decoded = raw.removingPercentEncoding ?? raw
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? urlString : trimmed
    }
}

// MARK: - HTML → plain text

/// Conservative HTML-to-plain-text conversion for the native article reader.
/// We deliberately avoid NSAttributedString's HTML importer (WebKit-backed,
/// main-thread-bound, and heavy); a tag-stripping pass into paragraphs is
/// predictable and fast for the site's simple server-rendered markup.
enum LibraryHTMLText {
    static func plainText(fromHTML html: String) -> String {
        var text = html
        // Remove non-content blocks entirely.
        text = text.replacingOccurrences(
            of: "<script[\\s\\S]*?</script>",
            with: " ",
            options: [.regularExpression, .caseInsensitive]
        )
        text = text.replacingOccurrences(
            of: "<style[\\s\\S]*?</style>",
            with: " ",
            options: [.regularExpression, .caseInsensitive]
        )
        text = text.replacingOccurrences(
            of: "<!--[\\s\\S]*?-->",
            with: " ",
            options: .regularExpression
        )
        // Turn line breaks and block-level boundaries into newlines.
        text = text.replacingOccurrences(
            of: "<br\\s*/?>",
            with: "\n",
            options: [.regularExpression, .caseInsensitive]
        )
        text = text.replacingOccurrences(
            of: "</(p|div|h1|h2|h3|h4|h5|h6|li|tr|blockquote|section|article)>",
            with: "\n\n",
            options: [.regularExpression, .caseInsensitive]
        )
        // Strip every remaining tag.
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeEntities(in: text)
    }

    /// The texts of a page's own headings (`<h1>` to `<h6>` in its markup),
    /// each as one line with its spaces closed up: the paragraphs that match
    /// one are drawn as headings. Pages from the site have none.
    static func headings(fromHTML html: String?) -> Set<String> {
        guard let html, !html.isEmpty,
              let regex = try? NSRegularExpression(pattern: "<h[1-6][^>]*>([\\s\\S]*?)</h[1-6]>", options: [.caseInsensitive])
        else { return [] }
        let ns = html as NSString
        var found = Set<String>()
        for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let text = closedUp(plainText(fromHTML: ns.substring(with: match.range(at: 1))))
            if !text.isEmpty { found.insert(text) }
        }
        return found
    }

    /// The places of the paragraphs that are the page's headings.
    static func headingParagraphs(_ paragraphs: [String], html: String?) -> Set<Int> {
        let names = headings(fromHTML: html)
        guard !names.isEmpty else { return [] }
        return Set(paragraphs.indices.filter { names.contains(closedUp(paragraphs[$0])) })
    }

    private static func closedUp(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// An article's paragraphs, as on desktop: its plain text cut at blank
    /// lines, each keeping its own line breaks. Where it has no blank line,
    /// the paragraphs of its markup if they are the same words, otherwise
    /// each line is a paragraph. With markup alone, that markup's paragraphs.
    static func articleParagraphs(plain: String?, html: String?) -> [String] {
        let markup = html ?? ""
        let isMarked = markup.range(of: "<[a-z!/]", options: [.regularExpression, .caseInsensitive]) != nil
        // The source's own line breaks are drawn as spaces.
        let laidOut = isMarked
            ? plainText(fromHTML: markup.replacingOccurrences(of: "[\\r\\n]+", with: " ", options: .regularExpression))
            : ""
        let text: String
        if let plain, !plain.isEmpty {
            text = plain
        } else if isMarked {
            return partsAtBlankLines(laidOut)
        } else {
            text = plainText(fromHTML: markup)
        }
        let lines = trimmedLines(text)
        guard lines.contains(where: { !$0.isEmpty }) else { return partsAtBlankLines(laidOut) }
        if lines.contains(where: \.isEmpty) { return partsAtBlankLines(text) }
        if !laidOut.isEmpty, words(of: text) == words(of: laidOut) { return partsAtBlankLines(laidOut) }
        return lines
    }

    private static func partsAtBlankLines(_ text: String) -> [String] {
        trimmedLines(text)
            .split(whereSeparator: \.isEmpty)
            .map { $0.joined(separator: "\n") }
    }

    /// The text's lines, none empty at either end, each trimmed.
    private static func trimmedLines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private static func words(of text: String) -> [Substring] {
        text.split(whereSeparator: \.isWhitespace)
    }

    private static func decodeEntities(in input: String) -> String {
        var text = input
        // Ordered so that "&amp;" is decoded last and never double-decodes.
        let namedEntities: [(String, String)] = [
            ("&nbsp;", " "),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&apos;", "'"),
            ("&rsquo;", "\u{2019}"),
            ("&lsquo;", "\u{2018}"),
            ("&ldquo;", "\u{201C}"),
            ("&rdquo;", "\u{201D}"),
            ("&ndash;", "\u{2013}"),
            ("&mdash;", "\u{2014}"),
            ("&hellip;", "\u{2026}"),
            ("&amp;", "&")
        ]
        for (entity, replacement) in namedEntities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        // Decode numeric character references like &#1601; (Arabic/Urdu text).
        while let range = text.range(of: "&#[0-9]{1,7};", options: .regularExpression) {
            let digits = String(text[range].dropFirst(2).dropLast(1))
            if let value = UInt32(digits), let scalar = Unicode.Scalar(value) {
                text.replaceSubrange(range, with: String(Character(scalar)))
            } else {
                text.replaceSubrange(range, with: " ")
            }
        }
        return text
    }
}

/// File-row icon controls share the library's raised surface and press response.
struct LibraryFileActionStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 48, height: 48)
            .background(LinearGradient(colors: [DIColor.surface, DIColor.sandstone],
                startPoint: .top, endPoint: .bottom), in: Circle())
            .overlay(Circle().stroke(DIColor.border, lineWidth: 1))
            .contentShape(Circle())
            .opacity(configuration.isPressed ? 0.78 : 1)
            .shadow(color: DIColor.primaryDeep.opacity(0.14), radius: configuration.isPressed ? 1 : 3, y: 2)
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}
