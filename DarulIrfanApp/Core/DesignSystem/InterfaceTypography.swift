import SwiftUI
import UIKit

/// Interface lettering follows the selected language without changing scripture fonts.
private struct DIInterfaceTypography: ViewModifier {
    let style: Font.TextStyle
    let weight: Font.Weight?
    let design: Font.Design
    /// Already scaled by the caller's ScaledMetric; do not scale twice.
    let scaledSize: CGFloat?
    /// The text is words that may shrink: Urdu gets the whole-ink renderer
    /// even so (`diWholeInk(evenWhenShrinking:)`).
    let wholeInkEvenWhenShrinking: Bool
    @Environment(\.locale) private var locale
    @AppStorage(AppFonts.nastaliqPreferenceKey) private var nastaliq = true
    /// A face set for one view tree (the tests measure Apple's Nastaliq
    /// with it); nil is the app's token, `AppFonts.interfaceUrduName`.
    @Environment(\.diInterfaceUrduFace) private var faceOverride

    private var urdu: Bool { locale.language.languageCode?.identifier == "ur" }

    private var font: Font {
        guard urdu, nastaliq,
              let name = faceOverride ?? AppFonts.interfaceUrduName else {
            let base = scaledSize.map { Font.system(size: $0, design: design) }
                ?? Font.system(style, design: design)
            return weight.map { base.weight($0) } ?? base
        }
        let uiStyle: UIFont.TextStyle
        switch style {
        case .largeTitle: uiStyle = .largeTitle
        case .title: uiStyle = .title1
        case .title2: uiStyle = .title2
        case .title3: uiStyle = .title3
        case .headline: uiStyle = .headline
        case .subheadline: uiStyle = .subheadline
        case .callout: uiStyle = .callout
        case .footnote: uiStyle = .footnote
        case .caption: uiStyle = .caption1
        case .caption2: uiStyle = .caption2
        default: uiStyle = .body
        }
        // Use the standard point size here; Font.custom applies Dynamic Type once.
        let size = UIFont.preferredFont(forTextStyle: uiStyle,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
        // The interface face's own size (Jameel Noori is set larger, see
        // `AppFonts.interfaceUrduSize`).
        let result = scaledSize.map { Font.custom(name, fixedSize: AppFonts.interfaceUrduSize($0, face: name)) }
            ?? Font.custom(name, size: AppFonts.interfaceUrduSize(size, face: name), relativeTo: style)
        if let weight { return result.weight(weight) }
        return style == .headline ? result.weight(.semibold) : result
    }

    /// Urdu lettering is drawn whole, not cut at the right edge
    /// (WholeInkText.swift), in either Urdu face. The language changes only
    /// with a new root (`.id(language)` in ReadyRootView), so this choice
    /// never swaps under a view that is on screen.
    @ViewBuilder
    func body(content: Content) -> some View {
        if urdu {
            content.font(font).diWholeInk(evenWhenShrinking: wholeInkEvenWhenShrinking)
        } else {
            content.font(font)
        }
    }
}

extension View {
    /// `wholeInkEvenWhenShrinking: true` marks a text that is words and may
    /// shrink (a `minimumScaleFactor` below 1, set anywhere on it): in Urdu
    /// it is still drawn whole. Leave it off for a lone sign, or for digits,
    /// times, punctuation or Latin letters alone (WholeInkText.swift says
    /// why).
    func diInterfaceFont(_ style: Font.TextStyle, weight: Font.Weight? = nil,
                         design: Font.Design = .default, scaledSize: CGFloat? = nil,
                         wholeInkEvenWhenShrinking: Bool = false) -> some View {
        modifier(DIInterfaceTypography(style: style, weight: weight, design: design, scaledSize: scaledSize,
                                       wholeInkEvenWhenShrinking: wholeInkEvenWhenShrinking))
    }
}

extension EnvironmentValues {
    /// The Urdu interface face for a view tree; nil is the app's own token.
    @Entry var diInterfaceUrduFace: String? = nil
}
