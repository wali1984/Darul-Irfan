import SwiftUI
import UIKit

/// One informational search hit rendered as an elevated "live panel": a gilded
/// domain crest, the title, and a highlighted native snippet. A press-and-hold
/// context menu offers a private, app-native reference for copying.
struct SearchResultRow: View {
    let result: SearchResult
    /// A work's name in the other language, quietly under its title.
    var secondTitle: String? = nil
    /// Plain-text reference placed on the pasteboard by "Copy reference".
    let reference: String

    /// Urdu/Arabic content blocks lay out right-to-left; row chrome (the
    /// domain crest) stays in the surrounding layout direction. Decided from
    /// the text shown, not the row's language: a Qur'an hit is filed as
    /// Arabic, but its snippet may be the English translation.
    private var isRightToLeftContent: Bool {
        ScriptDirection.isRightToLeft(result.snippet ?? result.title, fallbackLanguage: result.language)
    }

    private var isRightToLeftTitle: Bool {
        ScriptDirection.isRightToLeft(result.title, fallbackLanguage: result.language)
    }

    private var titleFont: Font {
        isRightToLeftTitle ? DIFont.urduBody() : .headline
    }

    private var snippetFont: Font {
        result.isQuranArabic ? DIFont.quranArabic(scale: 0.75) : (isRightToLeftContent ? DIFont.urduBody(scale: 0.85) : .subheadline)
    }

    var body: some View {
        DIElevatedCard(padding: DISpacing.md) {
            HStack(alignment: .top, spacing: DISpacing.md) {
                domainCrest
                textBlock
            }
        }
        .contextMenu {
            Button {
                UIPasteboard.general.string = reference
                DIHaptics.success()
            } label: {
                Label("Copy reference", systemImage: "doc.on.doc")
            }
        }
    }

    // A rounded emerald crest for the domain, echoing the seal's medallion.
    private var domainCrest: some View {
        Image(systemName: result.domain.iconName)
            .diInterfaceFont(.subheadline, weight: .semibold)
            .foregroundStyle(DIColor.actionForeground)
            .frame(width: 34, height: 34)
            .background(
                RoundedRectangle(cornerRadius: DIRadius.sm, style: .continuous)
                    .fill(DIColor.primary.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DIRadius.sm, style: .continuous)
                    .stroke(DIColor.accent.opacity(0.35), lineWidth: 1)
            )
            .accessibilityHidden(true)
    }

    private var textBlock: some View {
        VStack(alignment: .leading, spacing: DISpacing.xs) {
            (isRightToLeftTitle ? BookTextDrawing.urduName(result.title, scale: 1) : Text(verbatim: result.title))
                .font(titleFont)
                .foregroundStyle(DIColor.textPrimary)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, isRightToLeftTitle ? .rightToLeft : .leftToRight)
                .diWholeInk()

            if let secondTitle {
                LibraryCatalogueText(text: secondTitle, latinFont: .footnote, urduScale: 0.75)
                    .foregroundStyle(DIColor.textMuted)
                    .lineLimit(1)
            }

            if let snippet = result.snippet, !snippet.isEmpty {
                Text(drawnSnippet(from: snippet))
                    .font(snippetFont)
                    .foregroundStyle(result.isQuranArabic ? DIColor.scripture : DIColor.textMuted)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, isRightToLeftContent ? .rightToLeft : .leftToRight)
                    .diWholeInk()
            }

        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Keeps the shared snippet parser intact (marker handling preserved) and
    /// only tints the already-bolded match ranges emerald so hits truly stand
    /// out against the muted snippet text.
    private func highlightedSnippet(from snippet: String) -> AttributedString {
        var attributed = SearchSnippetFormatter.attributedSnippet(from: snippet)
        let matchRanges = attributed.runs
            .filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
            .map { $0.range }
        for range in matchRanges {
            attributed[range].foregroundColor = DIColor.actionForeground
        }
        return attributed
    }

    /// The snippet as its face draws it. The mushaf's waqf signs, which a
    /// book or the tafsir copies with the ayat it quotes, have a glyph only
    /// in the mushaf face, so outside an ayah they keep that face, as the
    /// reader keeps them.
    private func drawnSnippet(from snippet: String) -> AttributedString {
        let drawn = showingSmallHighZero(highlightedSnippet(from: snippet))
        return result.isQuranArabic ? drawn : BookTextDrawing.keepingWaqfMarks(drawn, scale: 0.85)
    }

    /// U+06DF is blank in the mushaf face and has no glyph in the Urdu face,
    /// so a word that holds it, in an ayah, the tafsir or a book, is drawn in
    /// Amiri Quran at the snippet's size, as the reader draws it: in an ayah
    /// and the tafsir only as far as the alif that carries the sign, in a
    /// book by the books' rule.
    private func showingSmallHighZero(_ highlighted: AttributedString) -> AttributedString {
        guard MushafFaceGaps.holdsSmallHighZero(highlighted.unicodeScalars) else { return highlighted }
        if result.isQuranArabic {
            return MushafFaceGaps.showingSmallHighZero(
                highlighted, in: DIFont.mushafAmiriWord(scale: 0.75), stopsAtTheCarrier: true
            )
        }
        guard isRightToLeftContent else { return highlighted }
        return BookTextDrawing.drawingSmallHighZero(
            highlighted, scale: 0.85, stopsAtTheCarrier: result.itemID.hasPrefix("tafsir|")
        )
    }
}
