import SwiftUI

/// Draws Urdu text with nothing cut at its frame.
///
/// SwiftUI's own text drawing ends at the text's frame. Nastaliq draws the
/// first letter of a line past that edge: the stroke of ک and گ and the heads
/// of ہ ی پ م ب ت ن reach up to about 0.38 em beyond where the line starts,
/// and an Urdu line starts at the right. That is the cut on the right side
/// of Urdu cards, labels and book pages.
///
/// This renderer draws the same lines, laid out exactly as SwiftUI laid them
/// out, and draws them whole. It adds no padding, so no line moves or wraps
/// differently; selection, sheets, shadows, gradients, truncation, timers,
/// strikethrough and numeric content transitions are as before (measured on
/// the simulator, 10 December 2026). An underline under it leaves gaps where
/// letters reach below the line. iOS 17 has no text renderer and keeps
/// SwiftUI's drawing.
@available(iOS 18.0, *)
struct WholeInkTextRenderer: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            context.draw(line)
        }
    }
}

/// Puts `WholeInkTextRenderer` on the text inside, except where that text
/// may shrink to fit. Under a renderer a shrinking text keeps the letters of
/// its own font shrunk, but a sign its font lacks, drawn alone from another
/// font, keeps its full size (measured: the salawat sign ﷺ by itself, in the
/// system font and in both Nastaliq faces). A `minimumScaleFactor` set
/// outside this modifier is seen here, and the modifier stands aside.
private struct WholeInk: ViewModifier {
    @Environment(\.minimumScaleFactor) private var shrink

    @ViewBuilder
    func body(content: Content) -> some View {
        if shrink < 1 {
            content
        } else if #available(iOS 18.0, *) {
            content.textRenderer(WholeInkTextRenderer())
        } else {
            content
        }
    }
}

extension View {
    /// Urdu text inside draws its letters whole (`WholeInkTextRenderer`).
    /// Put it right after the Urdu font and inside any `minimumScaleFactor`
    /// of that text, so the modifier can see it.
    func diWholeInk() -> some View {
        modifier(WholeInk())
    }
}
