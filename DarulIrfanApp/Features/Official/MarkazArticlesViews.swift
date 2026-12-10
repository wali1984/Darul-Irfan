import SwiftUI

// The Markaz's articles in Updates: where they stand among the official
// updates, a row of the list, and the article's own page. What the feed is
// and how it is kept is in `Services/MarkazArticles.swift`.

// MARK: - What Updates lists

/// One row of Updates: an official update, or an article of the Markaz's.
enum UpdatesEntry: Identifiable, Equatable {
    case update(OfficialFeedItem)
    case article(MarkazArticle)

    var id: String {
        switch self {
        case .update(let item): return "update:" + item.id
        case .article(let article): return "article:" + article.id
        }
    }
}

enum UpdatesListing {
    /// What a filter lists.
    ///
    /// Until the Markaz's list stands in (`MarkazArticlesDocument.standsIn`)
    /// every filter lists the official updates as before, the website's
    /// articles under "Articles". From then on "Articles" is the Markaz's
    /// list in the reader's language, and under "All" the Markaz's articles
    /// stand among the other updates by their day, in place of the
    /// website's. "Announcements and press" is listed from `UpdatesNews`.
    ///
    /// - Parameters:
    ///   - urdu: the reader's language; an article is listed when it was
    ///     written in it.
    ///   - feedHasMore: the feed has pages still to load. An article older
    ///     than every update loaded then waits for the page it belongs
    ///     after, so that a row never moves up the list as pages arrive.
    ///   - showsPosts: whether posts are listed (`UpdatesFilter.showsPosts`);
    ///     when they are not, no filter lists one.
    static func entries(
        filter: UpdatesFilter,
        feed: [OfficialFeedItem],
        articles: MarkazArticlesDocument,
        urdu: Bool,
        feedHasMore: Bool,
        showsPosts: Bool = UpdatesFilter.showsPosts
    ) -> [UpdatesEntry] {
        let feed = showsPosts ? withoutRepeatedPosts(feed) : feed.filter { !$0.isPost }
        guard articles.standsIn else {
            return feed.filter(filter.includes).map(UpdatesEntry.update)
        }
        let written = articles.articles(urdu: urdu)
        switch filter {
        case .articles:
            return written.map(UpdatesEntry.article)
        case .all:
            let updates = feed.filter { $0.source != .website }
            // The feed puts what the Markaz featured first, then the rest by
            // day: the featured stay first, and the articles take their
            // places among the rest.
            var listed = updates.filter(\.isFeatured).map(UpdatesEntry.update)
            var waiting = written[...]
            for update in updates where !update.isFeatured {
                while let article = waiting.first, article.publishedAt >= update.publishedAt {
                    listed.append(.article(article))
                    waiting.removeFirst()
                }
                listed.append(.update(update))
            }
            if !feedHasMore {
                listed.append(contentsOf: waiting.map(UpdatesEntry.article))
            }
            return listed
        case .videos, .posts, .announcements:
            return feed.filter(filter.includes).map(UpdatesEntry.update)
        }
    }

    // MARK: The same words on Facebook and on X

    /// How far apart two posts may be written and still be one saying.
    static let repeatedPostWindow: TimeInterval = 2 * 24 * 60 * 60
    /// The fewest characters for which one post's words, being the opening of
    /// another's, make them the same post. X cuts a long post short.
    static let repeatedPostOpening = 40

    /// The feed with a post listed once when the Sheikh's account wrote it on
    /// Facebook and on X.
    ///
    /// An X post is left out when a Facebook post written within two days of
    /// it says the same: the words are equal once links, capitals and
    /// spacing are set aside, or the words of one are the opening of the
    /// other's. The Facebook post stays: it carries the whole text. Nothing
    /// else is taken out, and the order is the feed's.
    static func withoutRepeatedPosts(_ feed: [OfficialFeedItem]) -> [OfficialFeedItem] {
        let onFacebook = feed.filter { $0.source == .facebook }
            .map { (written: $0.publishedAt, words: postWords($0)) }
            .filter { !$0.words.isEmpty }
        guard !onFacebook.isEmpty else { return feed }
        return feed.filter { item in
            guard item.source == .x else { return true }
            let words = postWords(item)
            guard !words.isEmpty else { return true }
            return !onFacebook.contains { other in
                abs(other.written.timeIntervalSince(item.publishedAt)) <= repeatedPostWindow
                    && sameWords(words, other.words)
            }
        }
    }

    /// A post's words for comparing: its text (its title when it has none)
    /// in small letters, without links, with one space between words and
    /// without the ellipsis a cut text ends in.
    static func postWords(_ item: OfficialFeedItem) -> String {
        var words = (item.body ?? item.title).lowercased()
            .split(whereSeparator: \.isWhitespace)
            .filter { !$0.hasPrefix("https://") && !$0.hasPrefix("http://") }
            .joined(separator: " ")
        while let last = words.last, last == "…" || last == "." || last.isWhitespace {
            words.removeLast()
        }
        return words
    }

    static func sameWords(_ one: String, _ other: String) -> Bool {
        if one == other { return true }
        let (shorter, longer) = one.count <= other.count ? (one, other) : (other, one)
        return shorter.count >= repeatedPostOpening && longer.hasPrefix(shorter)
    }
}

// MARK: - Picture

/// An article's picture, scaled to the width it is given. Its place is kept
/// from the size the feed names, so nothing moves when the file arrives.
@MainActor
struct MarkazArticlePictureView: View {
    let picture: MarkazArticlePicture
    var cornerRadius: CGFloat = 0

    var body: some View {
        Color.clear
            .aspectRatio(CGFloat(picture.shownAspectRatio), contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                AsyncImage(url: picture.url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        resting
                    default:
                        resting.overlay { ProgressView() }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .accessibilityHidden(true)
    }

    private var resting: some View {
        DIColor.primary.opacity(0.08)
    }
}

// MARK: - Row

/// An article as Updates lists it: its picture across the row when it has
/// one, then the kind and the day in small gold capitals, the title, how the
/// text begins, and the byline. Without a picture it is drawn like the other
/// updates, with the kind's tile.
@MainActor
struct MarkazArticleRow: View {
    let article: MarkazArticle
    /// The article's words in the language the list is in.
    let text: MarkazArticleText
    /// Whether `text` is the Urdu.
    let urdu: Bool
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let picture = article.picture {
                MarkazArticlePictureView(picture: picture)
            }
            HStack(alignment: .top, spacing: 14) {
                if article.picture == nil {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(DiscoverStyle.orbInk(gold: false))
                        .frame(width: 54, height: 54)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(DiscoverStyle.orb(gold: false))
                        )
                        .accessibilityHidden(true)
                }
                words
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The picture takes the row's corners; the panel behind keeps its
        // own edge and shadow.
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .diGlassPanel(cornerRadius: 22)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var words: some View {
        let opening = text.opening()
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                caption(Text("Article"))
                caption(Text(verbatim: "·"))
                caption(UpdatesSection.dayText(article.publishedAt, timeZone: .current))
            }
            .textCase(.uppercase)
            .foregroundStyle(DiscoverStyle.goldInk)
            if urdu {
                BookTextDrawing.urduName(text.title, scale: 0.95)
                    .font(DIFont.urduBody(scale: 0.95).weight(.bold))
                    .diWholeInk()
                    .foregroundStyle(DIColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !opening.isEmpty {
                    BookTextDrawing.urduName(opening, scale: 0.8)
                        .font(DIFont.urduBody(scale: 0.8))
                        .diWholeInk()
                        .foregroundStyle(DIColor.textMuted)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let byline = text.byline {
                    BookTextDrawing.urduName(byline, scale: 0.7)
                        .font(DIFont.urduBody(scale: 0.7))
                        .diWholeInk()
                        .foregroundStyle(DIColor.textMuted)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text(verbatim: text.title)
                    .diInterfaceFont(.subheadline, weight: .bold)
                    .foregroundStyle(DIColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if !opening.isEmpty {
                    Text(verbatim: opening)
                        .diInterfaceFont(.subheadline)
                        .foregroundStyle(DIColor.textMuted)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let byline = text.byline {
                    Text(verbatim: byline)
                        .diInterfaceFont(.caption)
                        .foregroundStyle(DIColor.textMuted)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func caption(_ text: Text) -> some View {
        text
            .diInterfaceFont(.caption2, weight: .heavy)
            .tracking(DiscoverStyle.tracking(1.2, in: locale))
    }
}

// MARK: - The article's page

/// An article of the Markaz's, read in the app: its picture, its title and
/// byline, and its text part by part as it was written. It is shown in the
/// reader's language when it was written in it, otherwise in the language it
/// has.
@MainActor
struct MarkazArticleView: View {
    let article: MarkazArticle
    /// The reader's text size.
    var scale: Double = 1
    @Environment(\.locale) private var locale
    /// Whether the mushaf index is built. Each paragraph is checked for
    /// Qur'anic quotations as it is drawn, on the main thread, so the text
    /// waits for `QuranQuotation.warmUp()` to build the index off that
    /// thread. The index is built once and kept while the app runs: for a
    /// later article the warm-up returns at once.
    @State private var quotationsReady = false

    private var showsUrdu: Bool {
        if DIBrand.readsUrdu(locale) { return article.urdu != nil }
        return article.english == nil
    }

    var body: some View {
        ScrollView {
            if let text = article.text(urdu: showsUrdu) {
                VStack(alignment: .leading, spacing: DISpacing.md) {
                    if let picture = article.picture {
                        MarkazArticlePictureView(picture: picture, cornerRadius: DIRadius.lg)
                    }
                    heading(text)
                    if quotationsReady {
                        DICard(padding: DISpacing.lg) {
                            VStack(alignment: .leading, spacing: DISpacing.md) {
                                ForEach(Array(text.blocks.enumerated()), id: \.offset) { _, block in
                                    part(block)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(DISpacing.xl)
                    }
                }
                .padding(DISpacing.md)
                .diResponsiveWidth()
                .environment(\.layoutDirection, showsUrdu ? .rightToLeft : .leftToRight)
            }
        }
        .diScreenBackground()
        .navigationTitle("Article")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await Task.detached(priority: .userInitiated) { QuranQuotation.warmUp() }.value
            quotationsReady = true
        }
    }

    private func heading(_ text: MarkazArticleText) -> some View {
        VStack(alignment: .leading, spacing: DISpacing.sm) {
            Text(article.publishedAt, format: .dateTime.day().month().year())
                .diInterfaceFont(.caption, weight: .semibold)
                .foregroundStyle(DiscoverStyle.goldInk)
            if showsUrdu {
                BookTextDrawing.urduName(text.title, scale: scale * 1.3)
                    .font(DIFont.urduBody(scale: scale * 1.3).weight(.bold))
                    .diWholeInk()
                    .foregroundStyle(DIColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(verbatim: text.title)
                    .diInterfaceFont(.title2, weight: .semibold, design: .serif)
                    .foregroundStyle(DIColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let byline = text.byline {
                if showsUrdu {
                    BookTextDrawing.urduName(byline, scale: 0.8)
                        .font(DIFont.urduBody(scale: 0.8))
                        .diWholeInk()
                        .foregroundStyle(DIColor.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(verbatim: byline)
                        .diInterfaceFont(.footnote)
                        .foregroundStyle(DIColor.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func part(_ block: MarkazArticleBlock) -> some View {
        switch block.kind {
        case .heading:
            if showsUrdu {
                BookTextDrawing.urduName(block.text, scale: scale * 1.12)
                    .font(DIFont.urduBody(scale: scale * 1.12).weight(.bold))
                    .diWholeInk()
                    .foregroundStyle(DIColor.primary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
            } else {
                Text(verbatim: block.text)
                    .diInterfaceFont(.title3, weight: .semibold, design: .serif)
                    .foregroundStyle(DIColor.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
        case .paragraph:
            written(block.text)
        case .quote:
            // A gold rule down the side the text begins on.
            written(block.text)
                .padding(.leading, DISpacing.md)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(DIColor.accent)
                        .frame(width: 3)
                }
                .padding(.vertical, DISpacing.xs)
        }
    }

    /// A paragraph as the Library's articles draw theirs, in either script.
    private func written(_ text: String) -> some View {
        FormattedBookPage(
            page: BookPageFormatter.articleParagraph(text),
            scale: scale,
            place: .article,
            language: showsUrdu ? "ur" : "en"
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
