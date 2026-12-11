import SwiftUI

// The panel at the head of the Zikr tab and its pieces, centred on glass (the
// owner: "Ayat and its translation needs to be centerd as well as add
// animations to it"): the living seal, the ayah with a band of gold light
// passing over it and slow rays turning behind, then the Silsila's own
// translation rising in under it, and the reference. `ZikrPoolPanel` puts the
// day's faces on it; Qur'an 13:28, which stood here alone before the pools,
// has left the page (owner, 2026-12-08: the page's ayah is 7:205).

// MARK: - The panel and its pieces

/// The glass panel at the head of the Zikr tab: the living seal, then what
/// the panel holds, with a soft gold glow from the top and the slow rays
/// behind.
struct ZikrPanelSurface<Content: View>: View {
    /// The living seal over the content. The emblem lives in the Our Sheikh
    /// card now (the Markaz look, owner, 11 December 2026): the seal stays
    /// only while the day's items are being found, as the panel's one
    /// content (`ZikrHeadPanel.showsSeal`).
    var showsSeal = true
    @ViewBuilder var content: () -> Content

    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(spacing: 10) {
            if showsSeal {
                DILivingSealMark(diameter: 56)
            }
            content()
        }
        .padding(.horizontal, DISpacing.md)
        .padding(.top, 22)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
        .background { lightBehind }
        .diGlassPanel(cornerRadius: 30)
    }

    /// A soft gold glow from the top and the slow rays, inside the panel.
    private var lightBehind: some View {
        ZStack {
            RadialGradient(
                colors: [DIColor.goldGlow.opacity(isDark ? 0.16 : 0.18), DIColor.goldGlow.opacity(0)],
                center: .top,
                startRadius: 0,
                endRadius: 280
            )
            DILightRays(color: isDark ? DIColor.goldGlow : Color(hex: 0xE0B75F), opacity: isDark ? 0.14 : 0.20)
        }
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
    }
}

/// An ayah on the panel: gilded, centred, a band of gold light passing over
/// it. `text` comes in the mushaf face.
struct ZikrPanelArabic: View {
    let text: Text

    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        text
            .foregroundStyle(isDark ? Color(hex: 0xF5D98A) : Color(hex: 0x0A5C40))
            .multilineTextAlignment(.center)
            .lineSpacing(6)
            .environment(\.layoutDirection, .rightToLeft)
            .diGoldTextShimmer(highlight: isDark ? Color(hex: 0xFFF7DA) : Color(hex: 0xD9A93C))
            .diGoldGlow(radius: isDark ? 12 : 8, opacity: isDark ? 0.55 : 0.35)
            .padding(.top, 6)
    }
}

/// A translation under the ayah, centred: Urdu right to left in the Urdu
/// face, English in the interface's.
struct ZikrPanelTranslation: View {
    let text: String
    let urdu: Bool

    var body: some View {
        if urdu {
            Text(verbatim: text)
                .font(DIFont.urduBody(scale: 0.95))
                .diWholeInk()
                .foregroundStyle(DIColor.textPrimary)
                .multilineTextAlignment(.center)
                .environment(\.layoutDirection, .rightToLeft)
                .frame(maxWidth: 300)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(verbatim: text)
                .diInterfaceFont(.subheadline, weight: .medium)
                .foregroundStyle(DIColor.textPrimary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 300)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The reference at the foot of the panel, in small gold capitals. A
/// narration's number is a label as printed ("2699a"), so its reference
/// keeps its own letters.
struct ZikrPanelReference: View {
    let text: String
    var keepsCase = false

    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(verbatim: text)
            .diInterfaceFont(.caption2, weight: .heavy)
            .tracking(DIBrand.readsUrdu(locale) ? 0 : 1.8)
            .textCase(keepsCase ? nil : .uppercase)
            .foregroundStyle(colorScheme == .dark ? DIColor.accent : Color(hex: 0x7A5A14))
    }
}
