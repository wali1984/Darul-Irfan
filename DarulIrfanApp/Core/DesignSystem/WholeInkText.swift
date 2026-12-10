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
///
/// A text known to be words opts in with `evenWhenShrinking: true` (and
/// interface text with `diInterfaceFont(_:wholeInkEvenWhenShrinking:)`): the
/// renderer then goes on even where it may shrink (measured: Urdu words, in
/// either Urdu face, and digits, Latin or emoji inside a line of words,
/// shrink as before under the renderer). It is a parameter, not a matter of
/// where the modifier sits, because a factor set inside this modifier
/// (closer to the text) is not seen here, and a renderer set higher up
/// reaches every text below: the order of two lines would decide between a
/// cut first letter and a sign at full size, and a later edit could change
/// it unseen. Leave it off where the text may be a lone sign, or only digits,
/// times, punctuation or Latin letters in the Nastaliq face: Apple's
/// Nastaliq face is not bundled, so its characters cannot be checked, and
/// the copy Google publishes is not the same font (it has the salawat sign,
/// which Apple's copy draws from another font). Those do not reach past
/// their frame, so they lose nothing.
private struct WholeInk: ViewModifier {
    /// True where the text is known to be words: the renderer goes on even
    /// when the text may shrink.
    var evenWhenShrinking = false
    @Environment(\.minimumScaleFactor) private var shrink

    @ViewBuilder
    func body(content: Content) -> some View {
        if shrink < 1 && !evenWhenShrinking {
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
    /// of that text, so the modifier can see it. Pass
    /// `evenWhenShrinking: true` for a text that is words and may shrink: it
    /// then gets the renderer wherever the factor is set (see `WholeInk`).
    func diWholeInk(evenWhenShrinking: Bool = false) -> some View {
        modifier(WholeInk(evenWhenShrinking: evenWhenShrinking))
    }
}
