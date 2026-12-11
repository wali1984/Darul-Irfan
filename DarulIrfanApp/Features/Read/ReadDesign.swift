import SwiftUI
import UIKit

// The Read tab's look (parity-spec/redesign/boards: Read, Book and
// BookReader): glass panels, the octagram surah badge, glossy orbs, a line of
// gold progress light and small-capital labels. Colours follow the boards in
// light and dark. Every movement here is still under Reduce Motion.

// MARK: - Colours

/// The boards' colours that the shared tokens do not carry, light and dark.
enum ReadPalette {
    /// Emerald text and icons on glass: #0B7250, #3FC596 at night.
    static var emeraldInk: Color { .inTheme(emeraldInkThemed, else: emeraldInkPlain) }
    private static let emeraldInkThemed = adaptive(light: 0x064B34, dark: 0x3FC596)
    private static let emeraldInkPlain = adaptive(light: 0x0B7250, dark: 0x3FC596)
    /// Small gold text, 4.5:1 on cream; the gold itself at night.
    static var goldInk: Color { .inTheme(goldInkThemed, else: goldInkPlain) }
    private static let goldInkThemed = adaptive(light: 0x5F4408, dark: 0xE0B75F)
    private static let goldInkPlain = adaptive(light: 0x7A5A14, dark: 0xE0B75F)
    /// Gold icons and rules: #B8913F, #E0B75F at night.
    static var goldLine: Color { .inTheme(goldLineThemed, else: goldLinePlain) }
    private static let goldLineThemed = adaptive(light: 0x946E22, dark: 0xE0B75F)
    private static let goldLinePlain = adaptive(light: 0xB8913F, dark: 0xE0B75F)
    /// The Arabic names in the surah list.
    static let arabicInk = adaptive(light: 0x0A5C40, dark: 0xF5D98A)
    /// The revelation-place pills.
    /// Makkah in gold, Madinah in green (owner, 11 December 2026).
    static var makkahInk: Color { .inTheme(makkahInkThemed, else: makkahInkPlain) }
    private static let makkahInkThemed = adaptive(light: 0x5F4408, dark: 0xE0B75F)
    private static let makkahInkPlain = adaptive(light: 0x7A5A14, dark: 0xE0B75F)
    static var madinahInk: Color { .inTheme(madinahInkThemed, else: madinahInkPlain) }
    private static let madinahInkThemed = adaptive(light: 0x064B34, dark: 0x3FC596)
    private static let madinahInkPlain = adaptive(light: 0x0B7250, dark: 0x3FC596)
    /// The hairline between rows on a glass panel.
    static let rowEdge = adaptive(light: 0x0B7250, lightAlpha: 0.08, dark: 0xFFFFFF, darkAlpha: 0.06)
    /// The track under a small toggle, a find field or a chip.
    static let chipTrack = adaptive(light: 0x0B7250, lightAlpha: 0.08, dark: 0xFFFFFF, darkAlpha: 0.08)
    /// The chosen side of a small toggle.
    static let chipOn = adaptive(light: 0xFFF4DF, dark: 0xFFFFFF, darkAlpha: 0.16)
    /// The light edge of glass.
    static var glassEdge: Color { .inTheme(glassEdgeThemed, else: glassEdgePlain) }
    private static let glassEdgeThemed = adaptive(light: 0xC6A253, lightAlpha: 0.50, dark: 0xE0B75F, darkAlpha: 0.35)
    private static let glassEdgePlain = adaptive(light: 0xFFFFFF, lightAlpha: 0.85, dark: 0xFFFFFF, darkAlpha: 0.14)
    /// The soft shadow under glass: emerald by day, black at night.
    static let softShadow = adaptive(light: 0x064B34, lightAlpha: 0.13, dark: 0x000000, darkAlpha: 0.45)
    /// The reader's page: paper by day, a warm dark page at night.
    static var paper: Color { .inTheme(paperThemed, else: paperPlain) }
    private static let paperThemed = adaptive(light: 0xFFFAF0, dark: 0x031F19)
    private static let paperPlain = adaptive(light: 0xFFFDF7, dark: 0x1B1914)
    /// Opaque backing keeps scrolling book text out of the page controls.
    static var readerControlSurface: Color { .inTheme(readerControlSurfaceThemed, else: readerControlSurfacePlain) }
    private static let readerControlSurfaceThemed = adaptive(light: 0xFCF4E8, dark: 0x042E27)
    private static let readerControlSurfacePlain = adaptive(light: 0xFCFAF3, dark: 0x181612)
    static let paperEdge = adaptive(light: 0xE0B75F, lightAlpha: 0.35, dark: 0xE0B75F, darkAlpha: 0.22)
    static let pageGlow = adaptive(light: 0xFBCE54, lightAlpha: 0.18, dark: 0xFBCE54, darkAlpha: 0.10)

    private static func adaptive(
        light: UInt32,
        lightAlpha: CGFloat = 1,
        dark: UInt32,
        darkAlpha: CGFloat = 1
    ) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? ReadPalette.uiColor(dark, alpha: darkAlpha)
                : ReadPalette.uiColor(light, alpha: lightAlpha)
        })
    }

    private static func uiColor(_ rgb: UInt32, alpha: CGFloat) -> UIColor {
        UIColor(
            red: CGFloat((rgb >> 16) & 0xFF) / 255.0,
            green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
            blue: CGFloat(rgb & 0xFF) / 255.0,
            alpha: alpha
        )
    }
}

// MARK: - Glass for long lists

extension View {
    /// The glass of `diGlassPanel` (material, a light edge and a soft shadow)
    /// for a long list such as the 114 surahs. The shadow is drawn from the
    /// panel's shape alone: one taken from every row would be redrawn on
    /// each frame of a scroll.
    func readGlassList(cornerRadius: CGFloat = 26) -> some View {
        modifier(DINightGlass(cornerRadius: cornerRadius))
    }

    /// A slow band of light passing across a hero card, clipped to its shape.
    func readSheen(cornerRadius: CGFloat = 26, period: Double = 7, strength: Double = 0.14) -> some View {
        modifier(ReadSheen(cornerRadius: cornerRadius, period: period, strength: strength))
    }
}

private struct ReadSheen: ViewModifier {
    let cornerRadius: CGFloat
    let period: Double
    let strength: Double
    @State private var phase: CGFloat = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay(
            GeometryReader { geo in
                if !reduceMotion {
                    LinearGradient(
                        colors: [.clear, Color.white.opacity(strength), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: geo.size.width * 0.4)
                    .offset(x: phase * geo.size.width * 1.6)
                    .onAppear {
                        withAnimation(.easeInOut(duration: period).repeatForever(autoreverses: false).delay(1.2)) {
                            phase = 1.2
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        )
    }
}

// MARK: - Labels

/// The small capitals over a card's title ("CONTINUE READING"). Urdu has no
/// capitals and takes no letter spacing.
struct ReadCaps: View {
    let titleKey: LocalizedStringKey
    var color: Color
    @Environment(\.locale) private var locale

    init(_ titleKey: LocalizedStringKey, color: Color = ReadPalette.goldInk) {
        self.titleKey = titleKey
        self.color = color
    }

    var body: some View {
        Text(titleKey)
            .diInterfaceFont(.caption2, weight: .heavy)
            .tracking(readsUrdu ? 0 : 1.6)
            .textCase(.uppercase)
            .foregroundStyle(color)
    }

    private var readsUrdu: Bool { locale.language.languageCode?.identifier == "ur" }
}

/// A group's title over its panel: small capitals, letter-spaced, muted.
struct ReadGroupTitle: View {
    let titleKey: LocalizedStringKey
    @Environment(\.locale) private var locale

    var body: some View {
        Text(titleKey)
            .diInterfaceFont(.footnote, weight: .heavy)
            .tracking(readsUrdu ? 0 : 1.2)
            .textCase(.uppercase)
            .foregroundStyle(DIColor.textMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DISpacing.xs)
            .padding(.top, DISpacing.xs)
            .accessibilityAddTraits(.isHeader)
    }

    private var readsUrdu: Bool { locale.language.languageCode?.identifier == "ur" }
}

/// The hairline between two rows of a glass panel.
struct ReadRowRule: View {
    var body: some View {
        Rectangle()
            .fill(ReadPalette.rowEdge)
            .frame(height: 1)
            .padding(.horizontal, 12)
            .accessibilityHidden(true)
    }
}

// MARK: - Badges and orbs

/// A number on a filled eight-pointed star: emerald for a Makkan surah or a
/// parah, gold for a Madinan surah.
struct ReadOctagramBadge: View {
    let number: Int
    var gold = false

    var body: some View {
        ZStack {
            DIOctagram(innerRatio: 0.76)
                .fill(gold ? Color(hex: 0xB48A2C) : Color(hex: 0x0B7250))
                .accessibilityHidden(true)
            Text("\(number)")
                .font(.system(size: 13, weight: .heavy).monospacedDigit())
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 5)
        }
        .frame(width: 40, height: 40)
    }
}

/// A small glossy orb holding a symbol: emerald, or gold for the treasures.
struct ReadOrb: View {
    let systemImage: String
    var gold = false
    var diameter: CGFloat = 40

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: diameter * 0.42, weight: .semibold))
            .foregroundStyle(gold ? Color(hex: 0x064B34) : Color.white)
            .frame(width: diameter, height: diameter)
            .background(
                Circle().fill(
                    RadialGradient(
                        colors: gold
                            ? [Color(hex: 0xFFE9A8), Color(hex: 0xE0B75F), Color(hex: 0xB48A2C)]
                            : [Color(hex: 0x34B98A), Color(hex: 0x0B7250), Color(hex: 0x064B34)],
                        center: UnitPoint(x: 0.32, y: 0.26),
                        startRadius: 0,
                        endRadius: diameter * 0.75
                    )
                )
            )
            .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 0.5))
            .shadow(color: ReadPalette.softShadow, radius: 7, y: 6)
            .accessibilityHidden(true)
    }
}

/// The gold play disc at the end of the Quran's Continue reading card.
struct ReadPlayDisc: View {
    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Color(hex: 0x064B34))
            .frame(width: 44, height: 44)
            .background(
                Circle().fill(
                    LinearGradient(
                        colors: [Color(hex: 0xFFE9A8), Color(hex: 0xE0B75F)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            )
            .shadow(color: DIColor.goldGlow.opacity(0.55), radius: 9)
            .accessibilityHidden(true)
    }
}

/// How far through: a thin line of light on a faint track.
struct ReadProgressLight: View {
    let fraction: Double
    var height: CGFloat = 5
    var track: Color = Color.white.opacity(0.18)
    var colors: [Color] = [Color(hex: 0xFFE9A8), Color(hex: 0xFBCE54)]
    var glows = true

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, geo.size.width * CGFloat(min(max(fraction, 0), 1))))
                    .shadow(color: glows ? DIColor.goldGlow.opacity(0.8) : Color.clear, radius: 5)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - Controls

/// The switch at the top of every reader's page: Quran | Hadith | Books.
struct ReadSectionPicker: View {
    @Binding var selection: ReadSection

    var body: some View {
        DISegmentedControl(
            items: ReadSection.allCases,
            title: { $0.title },
            selection: $selection
        )
    }
}

/// A small two-way toggle on the chip track (Surah | Parah): the chosen side
/// is a cream pill.
struct ReadChipToggle<Item: Hashable>: View {
    let items: [Item]
    let title: (Item) -> LocalizedStringKey
    @Binding var selection: Item
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                segment(item)
            }
        }
        .padding(3)
        // The glass of the Hadith and Books cards (owner, 11 December 2026).
        .readGlassList(cornerRadius: 27)
    }

    private func segment(_ item: Item) -> some View {
        let selected = item == selection
        return Button {
            DIHaptics.soft()
            if reduceMotion {
                selection = item
            } else {
                withAnimation(.easeInOut(duration: 0.2)) { selection = item }
            }
        } label: {
            Text(title(item))
                .diInterfaceFont(.subheadline, weight: selected ? .bold : .semibold, wholeInkEvenWhenShrinking: true)
                .foregroundStyle(selected ? DIColor.textPrimary : DIColor.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background {
                    if selected {
                        Capsule(style: .continuous)
                            .fill(ReadPalette.chipOn)
                            .shadow(color: ReadPalette.softShadow, radius: 4, y: 2)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The find field on the Quran and Hadith pages, on the chip track.
struct ReadFindField: View {
    let prompt: LocalizedStringKey
    @Binding var text: String

    var body: some View {
        HStack(spacing: DISpacing.sm) {
            Image(systemName: "magnifyingglass")
                .diInterfaceFont(.subheadline, weight: .semibold)
                .foregroundStyle(DIColor.textMuted)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .diInterfaceFont(.body)
                .accessibilityLabel(Text(prompt))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .foregroundStyle(DIColor.textPrimary)
            if !text.isEmpty {
                Button {
                    DIHaptics.light()
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(DIColor.textMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityLabel("Clear search text")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .readGlassList(cornerRadius: 22)
    }
}

// MARK: - Makkah and Madinah

/// Where a surah was revealed, as a small glass pill: the Kaaba for Makkah,
/// the Green Dome with its minaret for Madinah (owner, 11 December 2026),
/// drawn at the height of the words beside them.
struct RevelationPlaceMark: View {
    let place: QuranSurah.RevelationPlace
    @ScaledMetric(relativeTo: .caption) private var iconSize: CGFloat = 13
    @Environment(\.colorScheme) private var colorScheme

    private var tint: Color { place == .makkah ? ReadPalette.makkahInk : ReadPalette.madinahInk }

    var body: some View {
        HStack(spacing: 4) {
            Group {
                if place == .makkah { KaabaGlyph() } else { GreenDomeGlyph() }
            }
            .frame(width: iconSize, height: iconSize)
            .accessibilityHidden(true)
            Text(place == .makkah ? String(localized: "Makkah") : String(localized: "Madinah"))
                .diInterfaceFont(.caption, weight: .semibold)
                .foregroundStyle(tint)
        }
        .padding(.leading, 6)
        .padding(.trailing, DISpacing.sm)
        .padding(.vertical, DISpacing.xs)
        .background(
            Capsule(style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(colorScheme == .dark ? 0.24 : 0.16), tint.opacity(0.08)],
                                     startPoint: .top, endPoint: .bottom))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(LinearGradient(colors: [Color.white.opacity(colorScheme == .dark ? 0.28 : 0.85), tint.opacity(0.25)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
        )
    }
}

/// The Kaaba: the black cube, its gold band and its door.
private struct KaabaGlyph: View {
    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let body = CGRect(x: w * 0.12, y: h * 0.14, width: w * 0.76, height: h * 0.78)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: w * 0.08)
                    .fill(LinearGradient(colors: [Color(hex: 0x3A3A36), Color(hex: 0x0E0E0C)], startPoint: .top, endPoint: .bottom))
                    .frame(width: body.width, height: body.height)
                    .offset(x: body.minX, y: body.minY)
                Rectangle()
                    .fill(LinearGradient(colors: [Color(hex: 0xF3D88E), Color(hex: 0xC6A253)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: body.width, height: max(1, h * 0.12))
                    .offset(x: body.minX, y: body.minY + body.height * 0.22)
                RoundedRectangle(cornerRadius: w * 0.03)
                    .fill(Color(hex: 0xE0B75F))
                    .frame(width: body.width * 0.22, height: body.height * 0.34)
                    .offset(x: body.minX + body.width * 0.62, y: body.maxY - body.height * 0.40)
            }
        }
    }
}

/// The Prophet's Mosque: the Green Dome on its drum, and a minaret beside it.
private struct GreenDomeGlyph: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let green = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [Color(hex: 0x4FC08D), Color(hex: 0x14794F)]),
                startPoint: CGPoint(x: 0, y: h * 0.2), endPoint: CGPoint(x: 0, y: h))
            let gold = GraphicsContext.Shading.color(Color(hex: 0xE0B75F))
            // The minaret, at the left.
            context.fill(Path(CGRect(x: w * 0.08, y: h * 0.18, width: w * 0.13, height: h * 0.80)), with: .color(Color(hex: 0xC9B48A)))
            context.fill(Path(ellipseIn: CGRect(x: w * 0.065, y: h * 0.06, width: w * 0.16, height: h * 0.16)), with: green)
            // The drum and the dome.
            context.fill(Path(CGRect(x: w * 0.30, y: h * 0.62, width: w * 0.62, height: h * 0.36)), with: .color(Color(hex: 0xC9B48A)))
            var dome = Path()
            dome.move(to: CGPoint(x: w * 0.32, y: h * 0.64))
            dome.addQuadCurve(to: CGPoint(x: w * 0.61, y: h * 0.20), control: CGPoint(x: w * 0.32, y: h * 0.24))
            dome.addQuadCurve(to: CGPoint(x: w * 0.90, y: h * 0.64), control: CGPoint(x: w * 0.90, y: h * 0.24))
            dome.closeSubpath()
            context.fill(dome, with: green)
            // The finial.
            context.fill(Path(CGRect(x: w * 0.595, y: h * 0.02, width: w * 0.03, height: h * 0.2)), with: gold)
        }
    }
}

/// A card in the glass of the Hadith and Books lists (owner, 11 December
/// 2026): the surah's title and its Basmala.
struct ReadGlassCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(DISpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .readGlassList(cornerRadius: DIRadius.lg)
    }
}
