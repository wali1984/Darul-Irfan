import SwiftUI
import UIKit

/// Reads a book's text, one printed page at a time.
///
/// Distinct from `BookReaderView`, which renders the work's PDF through
/// PDFKit. This view shows the *text* layer: selectable, searchable, and
/// available with no download. A work can offer both.
///
/// Pages are rendered in a `LazyVStack` and stored one row per printed page
/// (largest ~10 KB). The library detail view builds its paragraphs eagerly,
/// which is what made a large body unrenderable; nothing here holds more than
/// the visible pages.
///
/// A page is set out as it is printed: headings, paragraphs, poetry line by
/// line, Arabic quotations, tables and captions, with its footnotes at the
/// foot of the page, in Urdu or English as each block is written. Arabic is
/// set as Qur'an only where the mushaf confirms it; other quotations are the
/// book's own text.
///
/// Where a page cites or quotes an ayah, quotes a narration or names a
/// narrator, those words open the ayah, the narration or the biography over
/// the page (`BookLinks.swift`).
///
/// A page number with no text keeps its place as a slim card that says so.
///
/// The page at the top of the screen is kept, so the book reopens there.
///
/// Each page is set on a softly lit sheet of paper (a warm dark page at
/// night) with its number at the foot between two gold rules. Inside the
/// app's one reader (`BookReaderScreen`), this view reports its pages and the
/// page on screen to `session` and goes where the session asks; the reader's
/// bars then carry Go to page.
struct BookTextPagesView: View {
    let item: ContentItem
    let dependencies: AppDependencies
    /// Page to open at, e.g. where a surah begins inside a parah volume when
    /// the Quran reader sends someone here. Nil opens where the reader left
    /// the book, or at the start.
    var startPage: Int?
    /// The reader's text size, as the article reader and the Quran use it.
    var fontScale: Double = 1
    /// Set by `BookReaderScreen`; nil when the view stands alone.
    var session: BookReaderSession? = nil
    /// Lets a reference in the text open over the page; nil leaves the text
    /// plain.
    var appState: AppState? = nil
    /// Turns the reader to one of the book's printed pages; nil where it has
    /// none to show.
    var onShowPrintedPage: ((Int) -> Void)? = nil

    /// The pages with text and, between them, those with none.
    @State private var entries: [BookTextEntry] = []
    @Environment(\.locale) private var locale
    /// Pages set out into headings, paragraphs, poetry and quotations.
    @State private var formatted: [String: BookPageFormatter.Page] = [:]
    @State private var isLoading = true
    @State private var loadFailed = false
    @State private var loadAttempt = 0
    @State private var hasScrolledToStart = false
    /// The printed page at the top of the screen.
    @State private var topPage: Int?
    /// The list can go no further up.
    @State private var isAtEnd = false
    /// The page asked for, while it is still the page being read.
    @State private var askedPage = BookTextAskedPage()
    @State private var showsGoToPage = false
    @State private var goToPageText = ""
    @State private var pendingPage: Int?
    /// The places on each printed page that open an ayah, a narration or a
    /// narrator's biography.
    @State private var links: [Int: [BookLink]] = [:]
    /// The reference a reader tapped, shown over the page.
    @State private var openedLink: BookLinkTarget?

    var body: some View {
        Group {
            if isLoading && entries.isEmpty {
                ProgressView()
                    .tint(DIColor.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if loadFailed {
                VStack(spacing: DISpacing.md) {
                    DIEmptyState(systemImage: "text.book.closed", titleKey: "Something went wrong",
                        messageKey: "The pages could not be loaded. Check your connection and try again — once opened, it stays available offline.")
                    Button("Try Again") { loadAttempt += 1 }
                        .buttonStyle(DICompactButtonStyle())
                }
            } else if entries.isEmpty {
                if session != nil && BookReadingHistory.hasPDF(item) {
                    // The reader is turning to the printed pages.
                    ProgressView()
                        .tint(DIColor.primary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    DIEmptyState(systemImage: "text.book.closed", titleKey: "This work could not be opened")
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: DISpacing.lg) {
                            ForEach(entries) { entry in
                                entryView(entry)
                                    .id(entry.id)
                            }
                        }
                        .scrollTargetLayout()
                        .padding(DISpacing.md)
                        .background(BookTextEndWatcher(isAtEnd: $isAtEnd))
                    }
                    .scrollPosition(id: $topPage, anchor: .top)
                    .onChange(of: topPage) { _, _ in keepPlace() }
                    // The last card cannot come to the top: where the list
                    // ends, a page asked for there is the page being read.
                    .onChange(of: isAtEnd) { _, _ in keepPlace() }
                    .onChange(of: pendingPage) { _, requested in
                        guard let requested else { return }
                        if let target = BookTextEntry.holding(requested, in: entries) {
                            let page = target.number(nearest: requested)
                            askedPage.ask(page)
                            // One already on show moves nothing: it has landed.
                            if let (top, through) = placesOnScreen {
                                _ = askedPage.pageOnScreen(top: top, through: through)
                            }
                            proxy.scrollTo(target.id, anchor: .top)
                            BookReadingPosition.save(page: page, bookID: item.id)
                            session?.currentPage = page
                        }
                        pendingPage = nil
                    }
                    .onAppear { scrollToStartIfNeeded(proxy) }
                }
            }
        }
        .diScreenBackground()
        .navigationTitle(Text(verbatim: WorkTitle(item, urduInterface: DIBrand.readsUrdu(locale)).text))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // In the reader, its floating bar carries Go to page.
            if session == nil && entries.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showsGoToPage = true
                    } label: {
                        Image(systemName: "arrow.down.to.line")
                    }
                    .accessibilityLabel(Text("Go to page"))
                }
            }
        }
        .alert("Go to page", isPresented: $showsGoToPage) {
            TextField("Page number", text: $goToPageText)
                .keyboardType(.numberPad)
            Button("Go") {
                let digits = SearchNormalizer.normalize(goToPageText).trimmingCharacters(in: .whitespaces)
                goToPageText = ""
                if let number = Int(digits) { pendingPage = number }
            }
            Button("Cancel", role: .cancel) { goToPageText = "" }
        } message: {
            if let first = entries.first?.id, let last = entries.last?.lastPage {
                Text("Pages \(first) to \(last)")
            }
        }
        // A page the reader's bars asked for, once the pages are here; one
        // asked for before they load is taken by `scrollToStartIfNeeded`.
        .onChange(of: session?.requestedPage) { _, requested in
            guard let requested, !entries.isEmpty else { return }
            pendingPage = requested
            session?.requestedPage = nil
        }
        .task(id: loadAttempt) {
            await load()
        }
        // What a tapped reference opens: the ayah with its tafsir, the
        // narration in its collection, or the narrator's biography.
        .sheet(item: $openedLink) { target in
            if let appState {
                switch target {
                case .ayah(let surah, let ayah):
                    TodayAyahTafsirSheet(
                        surahNumber: surah,
                        ayahNumber: ayah,
                        dependencies: dependencies,
                        appState: appState
                    )
                case .hadith(let canonicalID):
                    BookHadithSheet(canonicalID: canonicalID, dependencies: dependencies, appState: appState)
                case .narrator(let id):
                    NarratorBioSheet(narratorId: id, repository: dependencies.hadithRepository, appState: appState)
                }
            }
        }
    }

    @ViewBuilder
    private func entryView(_ entry: BookTextEntry) -> some View {
        switch entry {
        case .page(let page):
            pageView(page)
        case .noText(let numbers):
            BookNoTextCard(pages: numbers, onShowPrintedPage: onShowPrintedPage)
        }
    }

    /// One printed page on its sheet: its text, and its number at the foot.
    @ViewBuilder
    private func pageView(_ page: BookPage) -> some View {
        VStack(alignment: .leading, spacing: DISpacing.sm) {
            if let formattedPage = formatted[page.id] {
                FormattedBookPage(
                    page: formattedPage,
                    scale: fontScale,
                    place: .book,
                    // A page laid out from its text alone is here only as
                    // right-to-left text.
                    language: (page.layout ?? "").isEmpty ? "ur" : item.language,
                    links: appState == nil ? [] : (links[page.page] ?? []),
                    // A sentence cut by the page break is shown whole here:
                    // its words keep the links of the page they are printed on.
                    carriedLinks: appState == nil || formattedPage.carried == nil ? [] : (links[page.page + 1] ?? []),
                    onLink: { link in openedLink = BookLinkTarget(link.t) }
                )
            } else {
                pageText(page.text)
            }
            BookPageFolio(number: page.page)
        }
        .padding(.horizontal, 22)
        .padding(.top, 26)
        .padding(.bottom, 20)
        .background(BookPaper())
    }

    /// Direction and face follow the page's own script, not a fixed Urdu
    /// layout: the English Asrar-at-Tanzil volumes used to open right-aligned
    /// in Nastaliq. Deciding per page (with the book's language as the tie
    /// breaker) also keeps an English book's Urdu quotation pages readable.
    @ViewBuilder
    private func pageText(_ text: String) -> some View {
        if ScriptDirection.isRightToLeft(text, fallbackLanguage: item.language) {
            Text(verbatim: text)
                .font(DIFont.urduBody(scale: fontScale))
                .diWholeInk()
                .foregroundStyle(DIColor.textPrimary)
                .lineSpacing(CGFloat(10 * fontScale))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, .rightToLeft)
                .textSelection(.enabled)
        } else {
            Text(verbatim: text)
                .font(.system(size: bodyBaseSize * fontScale))
                .foregroundStyle(DIColor.textPrimary)
                .lineSpacing(CGFloat(5 * fontScale))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, .leftToRight)
                .textSelection(.enabled)
        }
    }

    @ScaledMetric(relativeTo: .body) private var bodyBaseSize: CGFloat = 17

    /// Opens at the page asked for (by the reader's bars or search, or by
    /// whoever opened the book), else where the reader left the book.
    private func scrollToStartIfNeeded(_ proxy: ScrollViewProxy) {
        guard !hasScrolledToStart, !entries.isEmpty else { return }
        let requested = session?.requestedPage
        guard let wanted = requested ?? startPage ?? BookReadingPosition.page(bookID: item.id) else { return }
        hasScrolledToStart = true
        if requested != nil { session?.requestedPage = nil }
        guard let target = BookTextEntry.holding(wanted, in: entries) else { return }
        let page = target.number(nearest: wanted)
        askedPage.ask(page)
        session?.currentPage = page
        DispatchQueue.main.async {
            proxy.scrollTo(target.id, anchor: .top)
        }
    }

    /// Saves and reports the page being read, as the list has come to rest.
    private func keepPlace() {
        guard let (top, through) = placesOnScreen else { return }
        let page = askedPage.pageOnScreen(top: top, through: through)
        BookReadingPosition.save(page: page, bookID: item.id)
        session?.currentPage = page
    }

    /// The place at the top and the last that cannot come any higher.
    private var placesOnScreen: (top: BookTextEntry, through: BookTextEntry)? {
        guard let topPage,
              let top = entries.first(where: { $0.id == topPage }),
              let last = entries.last else { return nil }
        return (top, isAtEnd ? last : top)
    }

    private func load() async {
        isLoading = true
        loadFailed = false
        session?.hasNoPages = false
        defer { isLoading = false }
        do {
            let loaded = try await dependencies.contentRepository.bookPages(bookID: item.id)
            try Task.checkCancellation()
            let language = item.language
            let prepared = await Task.detached(priority: .userInitiated) {
                BookPageFormatter.format(pages: loaded.filter {
                    BookPageFormatter.laidOutParts(of: $0) != nil
                        || ScriptDirection.isRightToLeft($0.text, fallbackLanguage: language)
                })
            }.value
            try Task.checkCancellation()
            let bookID = item.id
            let found = await Task.detached(priority: .userInitiated) {
                BookLinkProvider.shared.links(bookID: bookID)
            }.value
            try Task.checkCancellation()
            // The task runs again whenever the screen comes back into view:
            // only the first load sets the bars to the book's first page.
            let isFirstLoad = entries.isEmpty
            links = found
            formatted = prepared
            entries = BookTextEntry.entries(of: loaded)
            session?.pageNumbers = BookTextEntry.numbers(of: entries)
            session?.hasNoPages = entries.isEmpty
            if isFirstLoad, let first = entries.first?.id { session?.currentPage = first }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            loadFailed = true
        }
    }

}

/// One place in a book's text: a page with its words, or neighbouring page
/// numbers that have none (an empty page, or no page at all).
enum BookTextEntry: Identifiable, Equatable {
    case page(BookPage)
    case noText(ClosedRange<Int>)

    /// The first page number it stands for.
    var id: Int {
        switch self {
        case .page(let page): return page.page
        case .noText(let numbers): return numbers.lowerBound
        }
    }

    var lastPage: Int {
        switch self {
        case .page(let page): return page.page
        case .noText(let numbers): return numbers.upperBound
        }
    }

    /// Every page number from 1 to the book's last, in order. Empty for a
    /// book with no text at all, which opens as its printed pages.
    static func entries(of pages: [BookPage]) -> [BookTextEntry] {
        let written = pages.filter { !$0.text.isEmpty }.sorted { $0.page < $1.page }
        guard !written.isEmpty, let last = pages.map(\.page).max() else { return [] }
        var entries: [BookTextEntry] = []
        var next = 1
        for page in written {
            if page.page > next { entries.append(.noText(next...(page.page - 1))) }
            entries.append(.page(page))
            next = page.page + 1
        }
        if next <= last { entries.append(.noText(next...last)) }
        return entries
    }

    /// Every page number they stand for, for the bars, Go to page and the
    /// place kept: a card for 207 and 208 is both.
    static func numbers(of entries: [BookTextEntry]) -> [Int] {
        entries.flatMap { Array($0.id...$0.lastPage) }
    }

    /// `number`, or the nearest it stands for.
    func number(nearest number: Int) -> Int {
        min(max(number, id), lastPage)
    }

    /// The place that holds `number`, else the last one.
    static func holding(_ number: Int, in entries: [BookTextEntry]) -> BookTextEntry? {
        entries.first { $0.lastPage >= number } ?? entries.last
    }
}

/// A page the reader asked for (Go to page, the bars, the place kept). It
/// stays the page being read while it is on show: inside the card at the top,
/// or at the end of the book, whose last slim card never reaches the top.
struct BookTextAskedPage {
    private var page: Int?
    /// The place at the top when it was first on show.
    private var landedTop: Int?

    mutating func ask(_ number: Int) {
        page = number
        landedTop = nil
    }

    /// The page being read, with `top` at the top and `through` the last
    /// place that cannot come any higher: the book's last where the list is
    /// at its end, otherwise `top` itself.
    mutating func pageOnScreen(top: BookTextEntry, through: BookTextEntry) -> Int {
        guard let page else { return top.id }
        if top.id <= page && page <= through.lastPage {
            if landedTop == nil { landedTop = top.id }
            return page
        }
        // The end is told a moment after the top: only a move from where
        // the page landed lets it go.
        if let landedTop, landedTop != top.id { self.page = nil }
        return top.id
    }
}

/// Tells whether the scroll view it lies in shows the foot of its content.
private struct BookTextEndWatcher: View {
    @Binding var isAtEnd: Bool

    var body: some View {
        GeometryReader { content in
            Color.clear.onChange(of: showsFoot(content), initial: true) { _, shows in
                isAtEnd = shows
            }
        }
    }

    private func showsFoot(_ content: GeometryProxy) -> Bool {
        guard let shown = content.bounds(of: .scrollView) else { return false }
        return shown.maxY >= content.size.height - 2
    }
}

/// The slim card that stands for pages without text, with the way to the
/// printed page where the book has one.
private struct BookNoTextCard: View {
    let pages: ClosedRange<Int>
    var onShowPrintedPage: ((Int) -> Void)?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DIRadius.md, style: .continuous)
        VStack(alignment: .leading, spacing: DISpacing.xs) {
            number
                .diInterfaceFont(.footnote, weight: .heavy)
                .foregroundStyle(ReadPalette.goldLine)
            Text("This page has no text.")
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.textMuted)
            if let onShowPrintedPage {
                Button("See the printed page") { onShowPrintedPage(pages.lowerBound) }
                    .buttonStyle(DICompactButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
        .padding(.vertical, DISpacing.sm)
        .background(shape.fill(ReadPalette.paper))
        .overlay(shape.stroke(ReadPalette.paperEdge, lineWidth: 1))
    }

    private var number: Text {
        if pages.count == 1 {
            return Text("Page \(pages.lowerBound)")
        }
        return Text("Pages \(pages.lowerBound)–\(pages.upperBound)")
    }
}

/// Reads a book's text in the app's one reader, at a page when one is given.
/// Search results and the Quran reader's printed volumes open here; a work
/// that also has its PDF offers its printed pages beside the text.
struct BookTextReaderView: View {
    let item: ContentItem
    let dependencies: AppDependencies
    /// Page to open at; nil opens where the reader left the book.
    var startPage: Int?
    /// The reader's text size, as the article reader and the Quran use it.
    var fontScale: Double = 1
    /// Lets a reference in the text open over the page.
    var appState: AppState? = nil

    var body: some View {
        BookReaderScreen(
            item: item,
            dependencies: dependencies,
            mode: .text,
            startPage: startPage,
            appState: appState,
            fontScale: fontScale
        )
    }
}

/// The softly lit sheet a page of text is set on: paper by day, a warm dark
/// page at night, a little light at its head.
struct BookPaper: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        ZStack(alignment: .top) {
            shape.fill(ReadPalette.paper)
            RadialGradient(
                colors: [ReadPalette.pageGlow, Color.clear],
                center: .top,
                startRadius: 0,
                endRadius: 240
            )
            .frame(height: 120)
        }
        .clipShape(shape)
        .overlay(shape.stroke(ReadPalette.paperEdge, lineWidth: 1))
        .shadow(color: ReadPalette.softShadow, radius: 22, y: 14)
        .accessibilityHidden(true)
    }
}

/// A page's number at its foot, between two short gold rules.
struct BookPageFolio: View {
    let number: Int

    var body: some View {
        HStack(spacing: 10) {
            LinearGradient(
                colors: [ReadPalette.goldLine.opacity(0), ReadPalette.goldLine],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 1)
            Text(verbatim: "\(number)")
                .font(.footnote.weight(.heavy).monospacedDigit())
                .foregroundStyle(ReadPalette.goldLine)
            LinearGradient(
                colors: [ReadPalette.goldLine, ReadPalette.goldLine.opacity(0)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 1)
        }
        .padding(.top, DISpacing.md)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Page \(number)"))
    }
}

/// The page each book's text was left at, so it reopens there. Small, and
/// private to the device.
enum BookReadingPosition {
    private static func key(_ bookID: String) -> String { "bookText.page.\(bookID)" }

    static func save(page: Int, bookID: String) {
        UserDefaults.standard.set(page, forKey: key(bookID))
    }

    static func page(bookID: String) -> Int? {
        let page = UserDefaults.standard.integer(forKey: key(bookID))
        return page > 0 ? page : nil
    }
}

/// Text as `BookPageFormatter` laid it out: a book page, or the tafsir under
/// an ayah.
///
/// Each block takes its direction and face from its own script, so a page can
/// hold both: Urdu right to left in the Urdu face, and the English column of
/// an Asrar page left to right in the system face.
struct FormattedBookPage: View {
    let page: BookPageFormatter.Page
    /// The reader's text size.
    var scale: Double = 1
    /// Where the text is shown: some display rules hold only for books.
    var place: BookTextPlace = .other
    /// The language of the page: a block with no letters, or as many Latin as
    /// Arabic-script ones, follows it.
    var language = "ur"
    /// The places in this page's text that open an ayah, a narration or a
    /// narrator's biography. Empty leaves the text plain.
    var links: [BookLink] = []
    /// The next page's, for the words carried from it to the last paragraph.
    var carriedLinks: [BookLink] = []
    /// Called with the link a reader tapped.
    var onLink: ((BookLink) -> Void)? = nil
    @State private var showsContents = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .body) private var bodyBaseSize: CGFloat = 17

    var body: some View {
        Group {
            if page.isContents {
                DisclosureGroup(isExpanded: $showsContents) {
                    if let text = contentsText {
                        contentsList(text)
                    } else {
                        blockList
                    }
                } label: {
                    Label("Contents page", systemImage: "list.bullet")
                        .diInterfaceFont(.footnote, weight: .semibold)
                        .foregroundStyle(DIColor.textMuted)
                }
                .tint(DIColor.primary)
            } else {
                blockList
            }
        }
        .environment(\.layoutDirection, pageIsRightToLeft ? LayoutDirection.rightToLeft : .leftToRight)
        .modifier(BookLinkTaps(links: links + carriedLinks, onLink: onLink))
        // Each right-to-left block draws its first letter whole at the right
        // edge (`wholeInkIfRightToLeft`); nothing on a page shrinks to fit.
        // A left-to-right block is drawn as SwiftUI draws it.
    }

    private var pageIsRightToLeft: Bool { ScriptDirection.readsRightToLeft(language) }

    /// The rows of a contents page that has no layout of its own.
    private func contentsList(_ text: String) -> some View {
        let rightToLeft = isRightToLeft(text)
        return words(shown(text, rightToLeft: rightToLeft), urduSize: rightToLeft ? 0.85 : nil)
            .font(face(rightToLeft, size: 0.85))
            .foregroundStyle(DIColor.textMuted)
            .lineSpacing(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, rightToLeft ? LayoutDirection.rightToLeft : .leftToRight)
            .modifier(selection(text, rightToLeft: rightToLeft))
            .wholeInkIfRightToLeft(rightToLeft)
    }

    /// The text of a contents page from the original OCR, which is one
    /// paragraph of rows. Nil for a page set out from its own layout, whose
    /// blocks are shown instead.
    private var contentsText: String? {
        guard page.blocks.count == 1, page.footnotes.isEmpty,
              case .paragraph(let runs)? = page.blocks.first else { return nil }
        return plainText(runs)
    }

    private var blockList: some View {
        VStack(alignment: .leading, spacing: DISpacing.md) {
            if page.isPartlyUnreadable {
                unreadableNote
            }
            ForEach(Array(page.blocks.enumerated()), id: \.offset) { index, block in
                blockView(block, at: index)
            }
            if !page.footnotes.isEmpty {
                footnoteList
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: BookPageFormatter.Block, at index: Int) -> some View {
        switch block {
        case .heading(let text):
            heading(text, centred: page.centres(index))
        case .paragraph(let runs):
            paragraph(runs, carried: index == page.blocks.count - 1 ? page.carried : nil, centred: page.centres(index))
        case .quran(let text):
            linkedText(text, cutFrom: page.cutQuotation(at: index), rightToLeft: true, mushafScale: 0.8 * scale)
                .foregroundStyle(DIColor.scripture)
                .lineSpacing(8)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(DISpacing.md)
                .background(
                    RoundedRectangle(cornerRadius: DIRadius.md, style: .continuous)
                        .fill(DIColor.primary.opacity(0.07))
                )
                // Arabic runs right to left on an English page too.
                .environment(\.layoutDirection, .rightToLeft)
                .modifier(selection(text, rightToLeft: true))
                .diWholeInk()
        case .arabic(let text):
            arabicQuotation(text, cutFrom: page.cutQuotation(at: index))
        case .verse(let text):
            verse(text)
        case .table(let rows):
            if BookPageFormatter.isTranslationPairs(rows) {
                translationPairs(rows, quotes: page.quotes(ofTableAt: index))
            } else {
                table(rows)
            }
        case .caption(let text):
            caption(text)
        case .separator:
            sectionBreak
        }
    }

    /// A heading; centred on a title page, or over the verse it names.
    private func heading(_ text: String, centred: Bool = false) -> some View {
        let rightToLeft = isRightToLeft(text)
        // An Arabic word in a heading ("الٓمٓ" in a ruku line) is set in the mushaf's face, never the Urdu one.
        var drawn = Text(verbatim: "")
        for run in BookPageFormatter.headingRuns(text) {
            drawn = drawn + (run.isArabic
                ? Text.mushaf(verbatim: shown(run.text, rightToLeft: rightToLeft), scale: 0.8 * scale, showsSmallHighZero: place.showsSmallHighZero,
                              stopsAtTheCarrier: place.stopsAtTheCarrier)
                : words(shown(run.text, rightToLeft: rightToLeft), urduSize: rightToLeft ? 1.1 : nil))
        }
        return drawn
            .font(face(rightToLeft, size: 1.1).weight(.semibold))
            .foregroundStyle(DIColor.actionForeground)
            .multilineTextAlignment(centred ? .center : .leading)
            .frame(maxWidth: .infinity, alignment: centred ? .center : .leading)
            .padding(.top, DISpacing.xs)
            .environment(\.layoutDirection, rightToLeft ? LayoutDirection.rightToLeft : .leftToRight)
            .wholeInkIfRightToLeft(rightToLeft)
    }

    /// A paragraph; on a title page its lines are centred, as printed.
    private func paragraph(_ runs: [BookPageFormatter.Run], carried: BookPageFormatter.Carried?, centred: Bool = false) -> some View {
        let plain = plainText(runs)
        let rightToLeft = isRightToLeft(plain)
        return prose(runs, carried: carried)
            .font(face(rightToLeft))
            .foregroundStyle(DIColor.textPrimary)
            .lineSpacing(CGFloat((rightToLeft ? 10 : 5) * scale))
            .multilineTextAlignment(centred ? .center : .leading)
            .frame(maxWidth: .infinity, alignment: centred ? .center : .leading)
            .environment(\.layoutDirection, rightToLeft ? LayoutDirection.rightToLeft : .leftToRight)
            .modifier(selection(plain, rightToLeft: rightToLeft, drawnIn: runs.map(\.text)))
            .wholeInkIfRightToLeft(rightToLeft)
    }

    /// The break between two sections, where the page printed a row of stars
    /// or a rule: a short gold rule either side of a small star, centred.
    private var sectionBreak: some View {
        HStack(spacing: DISpacing.sm) {
            Capsule().fill(DIColor.accent.opacity(0.6)).frame(width: 44, height: 1)
            Image(systemName: "sparkle")
                .font(.system(size: 10 * CGFloat(scale)))
                .foregroundStyle(DIColor.accent)
            Capsule().fill(DIColor.accent.opacity(0.6)).frame(width: 44, height: 1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DISpacing.xs)
        .accessibilityHidden(true)
    }

    /// A quotation printed beside its translation
    /// (`BookPageFormatter.isTranslationPairs`): each quotation centred, in
    /// the scripture colour, over its translation. A quotation the mushaf
    /// confirms (`quotes`, row by row) has its words in the Qur'an face, as a
    /// quotation in prose has.
    private func translationPairs(_ rows: [[String]], quotes: [Range<Int>?]) -> some View {
        VStack(spacing: DISpacing.md) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                VStack(spacing: DISpacing.xs) {
                    if index < quotes.count, let quote = quotes[index] {
                        quotedPairLine(row[0], quote: quote)
                    } else {
                        pairLine(row[0], size: 1, color: DIColor.scripture)
                    }
                    pairLine(row[1], size: 0.9, color: DIColor.textPrimary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DISpacing.xs)
    }

    private func pairLine(_ text: String, size: Double, color: Color) -> some View {
        let rightToLeft = isRightToLeft(text)
        return words(shown(text, rightToLeft: rightToLeft), urduSize: rightToLeft ? size : nil)
            .font(face(rightToLeft, size: size))
            .foregroundStyle(color)
            .lineSpacing(CGFloat((rightToLeft ? 8 : 4) * scale))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .environment(\.layoutDirection, rightToLeft ? LayoutDirection.rightToLeft : .leftToRight)
            .modifier(selection(text, rightToLeft: rightToLeft))
            .wholeInkIfRightToLeft(rightToLeft)
    }

    /// The Qur'an face's size in a pair's quotation, as a share of its own
    /// (27). At one size that face draws its letters about a quarter shorter
    /// than the pair's Nastaliq (17). At 21.3 they stand as tall as the
    /// pair's own letters, so a confirmed quotation looks no smaller than one
    /// that is not. Prose keeps 0.72: there the quotation runs inside the
    /// sentence.
    /// Measured: Noto Nastaliq's alif is 87 of 100 and took 0.79; Jameel
    /// Noori's, as set here, is 75, so its Qur'an letters are as much smaller.
    private static var pairQuoteScale: Double {
        AppFonts.urduNastaliqName == AppFonts.jameelNooriName ? 0.68 : 0.79
    }

    /// A pair's quotation whose words, `quote` in UTF-16, the mushaf
    /// confirms: they are in the Qur'an face, as tall as the pair's own
    /// letters (`pairQuoteScale`), a list's mark before them and a citation
    /// after them in the pair's own face.
    private func quotedPairLine(_ text: String, quote: Range<Int>) -> some View {
        let rightToLeft = isRightToLeft(text)
        let lower = String.Index(utf16Offset: quote.lowerBound, in: text)
        let upper = String.Index(utf16Offset: quote.upperBound, in: text)
        let pieces = [String(text[..<lower]), String(text[lower..<upper]), String(text[upper...])]
        let drawn = shown(pieces, rightToLeft: rightToLeft)
        let urduSize: Double? = rightToLeft ? 1 : nil
        let line = words(drawn[0], urduSize: urduSize)
            + Text.mushaf(verbatim: drawn[1], scale: Self.pairQuoteScale * scale,
                          showsSmallHighZero: place.showsSmallHighZero, stopsAtTheCarrier: place.stopsAtTheCarrier)
            + words(drawn[2], urduSize: urduSize)
        return line
            .font(face(rightToLeft, size: 1))
            .foregroundStyle(DIColor.scripture)
            .lineSpacing(CGFloat((rightToLeft ? 8 : 4) * scale))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .environment(\.layoutDirection, rightToLeft ? LayoutDirection.rightToLeft : .leftToRight)
            .modifier(selection(text, rightToLeft: rightToLeft, drawnIn: pieces))
    }

    /// Arabic the mushaf does not confirm - a hadith, a du'a, a saying - set
    /// apart in the Arabic face, without the Qur'an's colour and panel.
    private func arabicQuotation(_ text: String, cutFrom quotation: BookPageFormatter.CutQuotation?) -> some View {
        linkedText(text, cutFrom: quotation, rightToLeft: true, mushafScale: 0.75 * scale)
            .foregroundStyle(DIColor.scripture)
            .lineSpacing(CGFloat(8 * scale))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            // The same card as the Qur'an's: every Arabic quotation is set apart alike.
            .padding(DISpacing.md)
            .background(
                RoundedRectangle(cornerRadius: DIRadius.md, style: .continuous)
                    .fill(DIColor.primary.opacity(0.07))
            )
            .padding(.vertical, DISpacing.xs)
            .environment(\.layoutDirection, .rightToLeft)
            .modifier(selection(text, rightToLeft: true))
            .diWholeInk()
    }

    /// A couplet or stanza: each printed line on a line of its own, centred
    /// as Urdu books set their verse. Where a line is wider than the page,
    /// the whole stanza is set a little smaller, to four fifths at least, so
    /// that its lines stay whole and of one size; a line still too wide is
    /// cut in two at the space nearest its middle
    /// (`BookPageFormatter.verseHalves`), so no word is left alone on a line.
    private func verse(_ text: String) -> some View {
        let rightToLeft = isRightToLeft(text)
        let lines = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return ViewThatFits(in: .horizontal) {
            verseLines(lines, rightToLeft: rightToLeft, size: 1, whole: true)
            verseLines(lines, rightToLeft: rightToLeft, size: 0.9, whole: true)
            verseLines(lines, rightToLeft: rightToLeft, size: 0.8, whole: true)
            verseLines(lines, rightToLeft: rightToLeft, size: 0.8, whole: false)
        }
        .frame(maxWidth: .infinity)
        .environment(\.layoutDirection, rightToLeft ? LayoutDirection.rightToLeft : .leftToRight)
        // Its lines are drawn one by one: Copy and Share take the whole stanza.
        .modifier(BookTextSelection(text: text, isIsolated: true))
        .wholeInkIfRightToLeft(rightToLeft)
    }

    /// A stanza's lines at `size`: each whole, as wide as it is (`whole`), or
    /// else each whole where it fits and in two halves where it does not.
    private func verseLines(_ lines: [String], rightToLeft: Bool, size: Double, whole: Bool) -> some View {
        let spacing = CGFloat((rightToLeft ? 12 : 6) * scale)
        return VStack(spacing: spacing) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                if whole {
                    verseLine(line, rightToLeft: rightToLeft, size: size)
                        .fixedSize(horizontal: true, vertical: false)
                } else {
                    ViewThatFits(in: .horizontal) {
                        verseLine(line, rightToLeft: rightToLeft, size: size)
                            .fixedSize(horizontal: true, vertical: false)
                        VStack(spacing: spacing) {
                            ForEach(Array(BookPageFormatter.verseHalves(line).enumerated()), id: \.offset) { _, half in
                                verseLine(half, rightToLeft: rightToLeft, size: size)
                            }
                        }
                    }
                }
            }
        }
    }

    private func verseLine(_ line: String, rightToLeft: Bool, size: Double) -> some View {
        // An Arabic line of the stanza is in the mushaf's face, never the Urdu one.
        (BookPageFormatter.isVowelledArabic(line)
            ? Text(verbatim: "") + Text.mushaf(verbatim: shown(line, rightToLeft: rightToLeft), scale: 0.8 * size * scale, showsSmallHighZero: place.showsSmallHighZero,
                          stopsAtTheCarrier: place.stopsAtTheCarrier)
            : keepingWaqfMarks(shown(line, rightToLeft: rightToLeft), urduSize: rightToLeft ? size : nil))
            .font(face(rightToLeft, size: size))
            .foregroundStyle(DIColor.textPrimary)
            .multilineTextAlignment(.center)
    }

    /// Words the reading could not make out are shown as "…"; a page with
    /// many (a handwritten letter, faint print) says so and points to the
    /// printed page.
    private var unreadableNote: some View {
        Label {
            Text("Some words on this page are shown as … — switch to Pages to see the printed page.")
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.textMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
        } icon: {
            Image(systemName: "eye.trianglebadge.exclamationmark")
                .foregroundStyle(DIColor.textMuted)
        }
        .padding(DISpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: DIRadius.sm, style: .continuous)
                .fill(DIColor.sandstone.opacity(0.6))
        )
        .accessibilityElement(children: .combine)
        // The note speaks the interface's language.
        .environment(
            \.layoutDirection,
            pageIsRightToLeft || DIBrand.readsUrdu(locale) ? LayoutDirection.rightToLeft : .leftToRight
        )
    }

    /// A table as printed: its cells in columns that share the width by what
    /// they hold (numbers narrow, titles wide), none narrower than its
    /// longest word, a rule between the rows. Where those cannot fit, each
    /// row is stacked, one cell under another. The row naming the columns is
    /// set in bold; a row naming a section spans the width. A row with fewer
    /// cells leaves the rest of its columns empty.
    private func table(_ rows: [[String]]) -> some View {
        let columns = max(1, rows.map(\.count).max() ?? 1)
        let layout = BookPageFormatter.tableLayout(rows)
        let rightToLeft = isRightToLeft(rows.joined().joined(separator: " "))
        let minimums = BookTableMeasure.columnMinimums(
            rows,
            layout: layout,
            font: rightToLeft
                ? DIFont.urduBodyUIFont(scale: 0.85 * scale, typeSize: dynamicTypeSize)
                : UIFont.systemFont(ofSize: bodyBaseSize * CGFloat(0.85 * scale)),
            enlargesSalawat: rightToLeft && place.followsBookRules,
            keepsNumbersWhole: rightToLeft && place.followsBookRules
        )
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 {
                    Divider().overlay(DIColor.border)
                }
                Group {
                    if BookPageFormatter.isSectionRow(row, columns: columns) {
                        let name = row.first { !$0.isEmpty } ?? ""
                        words(shown(name, rightToLeft: rightToLeft), urduSize: rightToLeft ? 0.9 : nil)
                            .font(face(rightToLeft, size: 0.9))
                            .fontWeight(.semibold)
                            .foregroundStyle(DIColor.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .modifier(selection(name, rightToLeft: rightToLeft))
                    } else {
                        WeightedColumns(
                            layout: layout,
                            minimums: minimums,
                            filled: (0..<columns).map { $0 < row.count && !row[$0].isEmpty },
                            spacing: DISpacing.sm,
                            stackSpacing: DISpacing.xs
                        ) {
                            ForEach(0..<columns, id: \.self) { column in
                                let cell = column < row.count ? row[column] : ""
                                wordsWithArabic(cell, rightToLeft: rightToLeft, size: 0.85)
                                    .font(face(rightToLeft, size: 0.85))
                                    .fontWeight(index == 0 && layout.hasHeaderRow ? .semibold : .regular)
                                    .foregroundStyle(index == 0 && layout.hasHeaderRow ? DIColor.textMuted : DIColor.textPrimary)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .modifier(selection(cell, rightToLeft: rightToLeft))
                            }
                        }
                    }
                }
                .padding(.vertical, DISpacing.xs)
            }
        }
        .padding(DISpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: DIRadius.sm, style: .continuous)
                .fill(DIColor.sandstone)
        )
        .environment(\.layoutDirection, rightToLeft ? LayoutDirection.rightToLeft : .leftToRight)
        .wholeInkIfRightToLeft(rightToLeft)
    }

    /// A cell's or a caption's words, its Arabic ones (`BookPageFormatter.headingRuns`) in the mushaf's face, never the Urdu one.
    private func wordsWithArabic(_ text: String, rightToLeft: Bool, size: Double) -> Text {
        var drawn = Text(verbatim: "")
        for run in BookPageFormatter.headingRuns(text) {
            drawn = drawn + (run.isArabic
                ? Text.mushaf(verbatim: shown(run.text, rightToLeft: rightToLeft), scale: 0.72 * size * scale, showsSmallHighZero: place.showsSmallHighZero,
                              stopsAtTheCarrier: place.stopsAtTheCarrier)
                : words(shown(run.text, rightToLeft: rightToLeft), urduSize: rightToLeft ? size : nil))
        }
        return drawn
    }

    private func caption(_ text: String) -> some View {
        let rightToLeft = isRightToLeft(text)
        return wordsWithArabic(text, rightToLeft: rightToLeft, size: 0.8)
            .font(face(rightToLeft, size: 0.8))
            .foregroundStyle(DIColor.textMuted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .environment(\.layoutDirection, rightToLeft ? LayoutDirection.rightToLeft : .leftToRight)
            .modifier(selection(text, rightToLeft: rightToLeft))
            .wholeInkIfRightToLeft(rightToLeft)
    }

    /// The page's footnotes after its text, small, under a short rule as a
    /// printed page sets them.
    private var footnoteList: some View {
        VStack(alignment: .leading, spacing: DISpacing.xs) {
            Rectangle()
                .fill(DIColor.border)
                .frame(width: 72, height: 1)
                .accessibilityHidden(true)
            ForEach(Array(page.footnotes.enumerated()), id: \.offset) { _, note in
                footnote(note)
            }
        }
        .padding(.top, DISpacing.xs)
    }

    private func footnote(_ text: String) -> some View {
        let rightToLeft = isRightToLeft(text)
        return linkedText(text, rightToLeft: rightToLeft, urduSize: rightToLeft ? 0.8 : nil)
            .font(face(rightToLeft, size: 0.8))
            .foregroundStyle(DIColor.textMuted)
            .lineSpacing(CGFloat((rightToLeft ? 6 : 3) * scale))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, rightToLeft ? LayoutDirection.rightToLeft : .leftToRight)
            .modifier(selection(text, rightToLeft: rightToLeft))
            .wholeInkIfRightToLeft(rightToLeft)
    }

    /// A stretch as it is drawn: in a right-to-left block of a book or an
    /// article, its dates, telephone numbers and references in isolates.
    private func shown(_ pieces: [String], rightToLeft: Bool) -> [String] {
        guard rightToLeft, place.followsBookRules else { return pieces }
        return BookTextDrawing.isolatingNumbers(pieces)
    }

    private func shown(_ text: String, rightToLeft: Bool) -> String {
        shown([text], rightToLeft: rightToLeft).joined()
    }

    /// `stretches` are what `shown` is given of the block, where that is not
    /// the whole of it: a number is looked for in each by itself, so that
    /// Copy never takes an isolate along.
    private func selection(_ text: String, rightToLeft: Bool, drawnIn stretches: [String]? = nil) -> BookTextSelection {
        BookTextSelection(
            text: text,
            isIsolated: rightToLeft && place.followsBookRules
                && (stretches ?? [text]).contains { !BookTextDrawing.numberTokens(in: $0).isEmpty }
        )
    }

    /// Words in a block's own face. In the Urdu face, `urduSize` times the
    /// reader's text size, the salawat sign and U+06DF are drawn as a book
    /// draws them.
    private func words(_ string: String, urduSize: Double?) -> Text {
        guard let urduSize, BookTextDrawing.needsDressing(string, place: place) else {
            return Text(verbatim: string)
        }
        return Text(BookTextDrawing.dressing(AttributedString(string), place: place, scale: urduSize * scale))
    }

    /// The mushaf's waqf signs are private-use characters only its font draws; a
    /// quotation that reached the prose or verse face keeps them in that font.
    private func keepingWaqfMarks(_ string: String, urduSize: Double?) -> Text {
        var text = Text(verbatim: "")
        var plain = String.UnicodeScalarView()
        for scalar in string.unicodeScalars {
            if (0xE000...0xF8FF).contains(scalar.value) {
                text = text + words(String(plain), urduSize: urduSize)
                plain = String.UnicodeScalarView()
                text = text + Text(verbatim: String(scalar)).font(DIFont.quranArabic(scale: (17.0 / 27.0) * scale))
            } else {
                plain.append(scalar)
            }
        }
        return text + words(String(plain), urduSize: urduSize)
    }

    /// The words of a link: tappable, underlined, in the tint the page gives
    /// its links.
    private func linkText(_ string: String, index: Int, mushafScale: Double?, urduSize: Double?) -> Text {
        var attributed = BookTextDrawing.link(string, index: index)
        guard let mushafScale else {
            if let urduSize, BookTextDrawing.needsDressing(string, place: place) {
                attributed = BookTextDrawing.dressing(attributed, place: place, scale: urduSize * scale)
            }
            return Text(attributed)
        }
        return Text.mushaf(attributed, scale: mushafScale, showsSmallHighZero: place.showsSmallHighZero,
                           stopsAtTheCarrier: place.stopsAtTheCarrier)
    }

    /// Words as they are: in the mushaf face at `mushafScale`, or in the face
    /// around them.
    private func unlinkedText(_ string: String, mushafScale: Double?, urduSize: Double?) -> Text {
        guard let mushafScale else { return words(string, urduSize: urduSize) }
        return Text.mushaf(verbatim: string, scale: mushafScale, showsSmallHighZero: place.showsSmallHighZero,
                           stopsAtTheCarrier: place.stopsAtTheCarrier)
    }

    /// A quotation or a footnote, tappable where one of the page's links
    /// names its words.
    private func linkedText(
        _ string: String,
        cutFrom quotation: BookPageFormatter.CutQuotation? = nil,
        rightToLeft: Bool,
        mushafScale: Double? = nil,
        urduSize: Double? = nil
    ) -> Text {
        // Links are found in the book's own words, without the isolates.
        let pieces = links.isEmpty ? [] : BookLinkMatcher.pieces(of: string, cutFrom: quotation, links: links)
        guard pieces.contains(where: { $0.link != nil }) else {
            return unlinkedText(shown(string, rightToLeft: rightToLeft), mushafScale: mushafScale, urduSize: urduSize)
        }
        var text = Text(verbatim: "")
        for (piece, drawn) in zip(pieces, shown(pieces.map(\.text), rightToLeft: rightToLeft)) {
            if let index = piece.link {
                text = text + linkText(drawn, index: index, mushafScale: mushafScale, urduSize: urduSize)
            } else {
                text = text + unlinkedText(drawn, mushafScale: mushafScale, urduSize: urduSize)
            }
        }
        // The empty first Text takes the quotation's face, as its words do.
        guard let mushafScale else { return text }
        return text.font(DIFont.quranArabic(scale: mushafScale))
    }

    /// Words of prose in the page's own face, the mushaf's waqf signs and the
    /// salutation sign kept in the face that draws them.
    private func plainProse(_ string: String, leftToRight: Bool) -> Text {
        guard leftToRight && string.contains("\u{FDFA}") else {
            return keepingWaqfMarks(string, urduSize: leftToRight ? nil : 1)
        }
        // Urdu locale's system fallback uses a tall Nastaliq ligature
        // that can collide with adjacent Latin lines. Keep the same
        // symbol, explicitly set in the bundled Arabic body face.
        var text = Text(verbatim: "")
        let parts = string.components(separatedBy: "\u{FDFA}")
        for (partIndex, part) in parts.enumerated() {
            if partIndex > 0 {
                text = text + Text(verbatim: "\u{FDFA}")
                    .font(DIFont.quranArabic(scale: (17.0 / 27.0) * scale))
            }
            text = text + Text(verbatim: part)
        }
        return text
    }

    /// A run that holds one of the page's links, cut at the link so that its
    /// words can be tapped; nil when the run holds none.
    private func linkedRun(_ run: BookPageFormatter.Run, pieces: [BookLinkMatcher.Piece], leftToRight: Bool) -> Text? {
        guard pieces.contains(where: { $0.link != nil }) else { return nil }
        let quoted = run.isQuranic || run.isArabic
        let mushafScale: Double? = quoted ? 0.72 * scale : nil
        var text = Text(verbatim: "")
        for (piece, drawn) in zip(pieces, shown(pieces.map(\.text), rightToLeft: !leftToRight)) {
            var part: Text
            if let index = piece.link {
                part = linkText(drawn, index: index, mushafScale: mushafScale, urduSize: leftToRight ? nil : 1)
            } else if quoted {
                part = unlinkedText(drawn, mushafScale: mushafScale, urduSize: nil)
            } else {
                part = plainProse(drawn, leftToRight: leftToRight)
            }
            if quoted {
                part = part.foregroundStyle(DIColor.scripture)
            }
            text = text + part
        }
        return text
    }

    /// Prose, with a short Qur'anic quotation kept inline in the Qur'an face
    /// and a printed line break kept where the paragraph had one.
    private func prose(_ runs: [BookPageFormatter.Run], carried: BookPageFormatter.Carried?) -> Text {
        let leftToRight = !isRightToLeft(plainText(runs))
        let linkedPieces: [[BookLinkMatcher.Piece]] = links.isEmpty && carriedLinks.isEmpty ? [] :
            BookLinkMatcher.pieces(ofParagraph: runs, carried: carried, links: links, carriedLinks: carriedLinks)
        var text = Text(verbatim: "")
        for (index, run) in runs.enumerated() {
            var pieces = index < linkedPieces.count ? linkedPieces[index] : []
            // A run that opens with a mark (a pause sign after a quotation,
            // U+06DF) takes the space before it, so that the mark has
            // something to sit on in its own face. A link takes no space.
            let takesSpace = index > 0 && !run.startsLine && pieces.first?.link == nil
                && run.text.unicodeScalars.first.map { place.givesTheSpaceBefore($0) } == true
            if takesSpace && !pieces.isEmpty { pieces[0].text = " " + pieces[0].text }
            let linked = linkedRun(run, pieces: pieces, leftToRight: leftToRight)
            if index > 0 && !takesSpace { text = text + Text(verbatim: run.startsLine ? "\n" : " ") }
            if let linked {
                text = text + linked
                continue
            }
            let drawn = (takesSpace ? " " : "") + shown(run.text, rightToLeft: !leftToRight)
            if run.isQuranic || run.isArabic {
                text = text + Text.mushaf(verbatim: drawn, scale: 0.72 * scale, showsSmallHighZero: place.showsSmallHighZero,
                                          stopsAtTheCarrier: place.stopsAtTheCarrier)
                    .foregroundStyle(DIColor.scripture)
            } else {
                text = text + plainProse(drawn, leftToRight: leftToRight)
            }
        }
        return text
    }

    /// The runs' words as plain text, printed line breaks kept.
    private func plainText(_ runs: [BookPageFormatter.Run]) -> String {
        var text = ""
        for (index, run) in runs.enumerated() {
            if index > 0 { text += run.startsLine ? "\n" : " " }
            text += run.text
        }
        return text
    }

    /// The Urdu face for Arabic-script text, the system face for Latin text,
    /// at `size` times the reader's text size.
    private func face(_ rightToLeft: Bool, size: Double = 1) -> Font {
        rightToLeft
            ? DIFont.urduBody(scale: size * scale)
            : Font.system(size: bodyBaseSize * CGFloat(size * scale))
    }

    /// Arabic script reads right to left. Text with no letters (a row of
    /// stars or numbers) follows the page.
    func isRightToLeft(_ text: String) -> Bool {
        ScriptDirection.isRightToLeft(text, fallbackLanguage: language)
    }
}

private extension View {
    /// The whole-ink renderer (WholeInkText.swift) on a right-to-left block
    /// of a page, whose lines start at its right edge. A left-to-right block
    /// is drawn as SwiftUI draws it: English text looks exactly as before,
    /// its dotted link underlines unbroken.
    @ViewBuilder
    func wholeInkIfRightToLeft(_ rightToLeft: Bool) -> some View {
        if rightToLeft {
            diWholeInk()
        } else {
            self
        }
    }
}

/// Decides reading direction from the text itself.
enum ScriptDirection {
    /// True when Arabic-script letters outnumber Latin ones. Ties and
    /// letterless text fall back to the language the content is labelled with.
    static func isRightToLeft(_ text: String, fallbackLanguage: String?) -> Bool {
        var arabic = 0
        var latin = 0
        for scalar in text.unicodeScalars.prefix(4000) {
            switch scalar.value {
            case 0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF:
                arabic += 1
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F:
                latin += 1
            default:
                break
            }
        }
        if arabic == latin {
            return readsRightToLeft(fallbackLanguage)
        }
        return arabic > latin
    }

    /// A language written in Arabic script: Urdu, Arabic and the books'
    /// Punjabi ("pa").
    static func readsRightToLeft(_ language: String?) -> Bool {
        guard let code = language?.lowercased() else { return false }
        return code.hasPrefix("ur") || code.hasPrefix("ar") || code.hasPrefix("pa")
    }

    /// Whether the text holds letters of the Arabic script (U+0620 to
    /// U+064A, U+066E to U+06D3, U+06FA to U+06FC); signs, marks and digits
    /// do not count. A text that has them is words, which the whole-ink
    /// renderer draws whole even while they shrink (WholeInkText.swift).
    static func hasArabicLetters(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x0620...0x064A, 0x066E...0x06D3, 0x06FA...0x06FC: return true
            default: return false
            }
        }
    }
}


/// A row of a table's cells. Its columns share the proposed width by weight
/// (numbers narrow, titles wide), none narrower than its longest word; where
/// those do not fit, the cells stand one under another in their own order.
/// Every row is given the same minimums, so a table stacks as a whole. Placed
/// from the leading edge, so a right-to-left table runs from the right.
struct WeightedColumns: Layout {
    var layout: BookPageFormatter.TableLayout
    var minimums: [Double]
    /// The cells with words: an empty one takes no room in a stacked row.
    var filled: [Bool]
    var spacing: CGFloat
    var stackSpacing: CGFloat

    /// Nil where the row is stacked.
    private func widths(for total: CGFloat) -> [CGFloat]? {
        BookPageFormatter.tableWidths(
            available: Double(total),
            spacing: Double(spacing),
            minimums: minimums,
            layout: layout
        )?.map { CGFloat($0) }
    }

    private func height(of subview: LayoutSubview, width: CGFloat) -> CGFloat {
        subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let proposed = proposal.width ?? 320
        let width = proposed.isFinite ? max(0, proposed) : 320
        if let columns = widths(for: width) {
            let tallest = zip(subviews, columns).map { height(of: $0, width: $1) }.max() ?? 0
            return CGSize(width: width, height: tallest)
        }
        let heights = zip(subviews, filled).filter { $0.1 }.map { height(of: $0.0, width: width) }
        let gaps = stackSpacing * CGFloat(max(0, heights.count - 1))
        return CGSize(width: width, height: heights.reduce(0, +) + gaps)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if let columns = widths(for: bounds.width) {
            var x = bounds.minX
            for (subview, width) in zip(subviews, columns) {
                subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                              proposal: ProposedViewSize(width: width, height: nil))
                x += width + spacing
            }
            return
        }
        var y = bounds.minY
        for (subview, hasWords) in zip(subviews, filled) {
            subview.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: hasWords ? nil : 0))
            if hasWords { y += height(of: subview, width: bounds.width) + stackSpacing }
        }
    }
}
