import SwiftUI
import UIKit

// The Halqah tab's own pieces, drawn as its board (parity-spec/redesign/
// boards/Halqah.dc.html) draws them: the brand header on glass, the small
// capital labels over each group, the glass lists of rows with their
// coloured symbol tiles, and the Silsila's star turning slowly behind the
// page. Settings uses the same rows, so every setting reads the same.

// MARK: - Colours

/// The board's colours that the design system has no token for.
enum HalqahInk {
    /// Small gold text: #7A5A14 on cream, #E0B75F at night, for 4.5:1.
    static let goldText = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 224.0 / 255.0, green: 183.0 / 255.0, blue: 95.0 / 255.0, alpha: 1)
            : UIColor(red: 122.0 / 255.0, green: 90.0 / 255.0, blue: 20.0 / 255.0, alpha: 1)
    })

    /// The soft gold glow at the top of the page, fainter at night.
    static let pageGlow = Color(uiColor: UIColor { traits in
        UIColor(red: 251.0 / 255.0, green: 206.0 / 255.0, blue: 84.0 / 255.0, alpha: traits.userInterfaceStyle == .dark ? 0.15 : 0.26)
    })

    static let tileGreen = LinearGradient(
        colors: [Color(hex: 0x13A06F), Color(hex: 0x0B7250)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let tileGold = LinearGradient(
        colors: [Color(hex: 0xFFE9A8), Color(hex: 0xE0B75F)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - Brand header

/// The tab's brand card (the Markaz look, owner, 11 December 2026): the
/// painting of the Markaz for the prayer of the moment along its top, fading
/// at its top and bottom and drifting slowly, Search in its top corner; under
/// it the living Silsila seal, Darul Irfan, the site's tagline and the
/// Silsila's name. Without a painting (`period` nil) the card is as it was:
/// the seal beside the words, on glass.
struct HalqahBrandHeader: View {
    /// The painting's prayer; nil draws the card without one.
    var period: PrayerTheme.Period? = nil
    /// Opens Search, from the card's corner.
    var onSearch: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let period {
            scene(period)
        } else {
            plain
        }
    }

    private var plain: some View {
        HStack(spacing: DISpacing.md) {
            DILivingSealMark(diameter: 54)
                .accessibilityHidden(true)
            words(alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
        .padding(.leading, 14)
        .padding(.trailing, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .diGlassPanel(cornerRadius: 26)
    }

    private func scene(_ period: PrayerTheme.Period) -> some View {
        VStack(spacing: 10) {
            TodayMarkazPainting(period: period)
                .frame(maxWidth: .infinity)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.22),
                            .init(color: .black, location: 0.78),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .top, endPoint: .bottom)
                )
                .id(period)
                .transition(.opacity)
            DILivingSealMark(diameter: 62)
                .accessibilityHidden(true)
                .padding(.top, -34)
            words(alignment: .center)
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .diGlassPanel(cornerRadius: 26)
        .overlay(alignment: .topTrailing) {
            if let onSearch {
                Button(action: onSearch) {
                    TodayGlassCircle(ink: TodaySceneInk(period.isNight ? .dark : .light)) {
                        Image(systemName: "magnifyingglass")
                    }
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityLabel(Text("Search"))
                .padding(10)
            }
        }
        .animation(.easeInOut(duration: 1.2), value: period)
    }

    private func words(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            // Darul Irfan in the reader's language, as Today shows it.
            Text("Darul Irfan")
                .diInterfaceFont(.title3, weight: .heavy, scaledSize: period == nil ? nil : 23)
                .foregroundStyle(DIColor.textPrimary)
            Text(LocalizedStringKey(DIBrand.tagline))
                .diInterfaceFont(.footnote, weight: .semibold)
                .foregroundStyle(HalqahInk.goldText)
            Text("Silsila Naqshbandia Owaisiah")
                .diInterfaceFont(.caption, weight: .medium)
                .foregroundStyle(DIColor.textMuted)
        }
        .multilineTextAlignment(alignment == .center ? .center : .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Section label

/// The small capital label over a group of rows ("MY HALQAHS", "SILSILA").
/// Urdu is never spaced out, and has no capitals to change to.
struct HalqahSectionLabel: View {
    let titleKey: LocalizedStringKey
    @Environment(\.locale) private var locale

    var body: some View {
        Text(titleKey)
            .diInterfaceFont(.footnote, weight: .heavy)
            .tracking(DIBrand.readsUrdu(locale) ? 0 : 1.2)
            .textCase(.uppercase)
            .foregroundStyle(DIColor.textMuted)
            .padding(.horizontal, DISpacing.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Glass list

/// Rows on one glass panel, as the board's lists are. The rows are divided
/// with `HalqahRowDivider`.
struct HalqahGlassList<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .diGlassPanel(cornerRadius: 24)
    }
}

/// The hairline between two rows of a glass list.
struct HalqahRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(DIColor.primary.opacity(0.08))
            .frame(height: 1)
            .padding(.horizontal, 12)
            .accessibilityHidden(true)
    }
}

/// The colour of a row's symbol tile.
enum HalqahRowTint {
    case green, gold, danger
}

/// A row's symbol on its small rounded tile: emerald, gold, or the soft red
/// of a destructive action.
struct HalqahRowTile: View {
    let systemImage: String
    var tint: HalqahRowTint = .green
    /// Turns an arrow to point the way Urdu reads.
    var mirrors = false
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 32

    var body: some View {
        Image(systemName: systemImage)
            .diInterfaceFont(.footnote, weight: .semibold)
            .foregroundStyle(foreground)
            .flipsForRightToLeftLayoutDirection(mirrors)
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tileFill))
            .accessibilityHidden(true)
    }

    private var foreground: Color {
        switch tint {
        case .green: return Color.white
        case .gold: return Color(hex: 0x064B34)
        case .danger: return DIColor.danger
        }
    }

    private var tileFill: AnyShapeStyle {
        switch tint {
        case .green: return AnyShapeStyle(HalqahInk.tileGreen)
        case .gold: return AnyShapeStyle(HalqahInk.tileGold)
        case .danger: return AnyShapeStyle(DIColor.danger.opacity(0.12))
        }
    }
}

/// One row of a glass list: its symbol tile, its name, a value at a glance,
/// and a chevron (or the menu's up-and-down chevron).
struct HalqahListRowLabel: View {
    let titleKey: LocalizedStringKey
    let systemImage: String
    var value: Text? = nil
    var tint: HalqahRowTint = .green
    var mirrorsSymbol = false
    var showsChevron = true
    var chevronSymbol = "chevron.forward"
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52

    var body: some View {
        HStack(spacing: 12) {
            HalqahRowTile(systemImage: systemImage, tint: tint, mirrors: mirrorsSymbol)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DISpacing.sm) {
                    rowTitle.fixedSize()
                    Spacer(minLength: DISpacing.sm)
                    if let value { rowValue(value).fixedSize() }
                }
                VStack(alignment: .leading, spacing: 4) {
                    rowTitle.fixedSize(horizontal: false, vertical: true)
                    if let value { rowValue(value).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if showsChevron {
                Image(systemName: chevronSymbol)
                    .diInterfaceFont(.caption, weight: .bold)
                    .foregroundStyle(DIColor.textMuted)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var rowTitle: some View {
        Text(titleKey)
            .diInterfaceFont(.subheadline, weight: .semibold)
            .foregroundStyle(tint == .danger ? DIColor.danger : DIColor.textPrimary)
            .multilineTextAlignment(.leading)
    }

    private func rowValue(_ value: Text) -> some View {
        value.diInterfaceFont(.subheadline, weight: .medium)
            .foregroundStyle(DIColor.textMuted)
            .multilineTextAlignment(.leading)
    }

}

// MARK: - The turning star

/// Two squares, one turned on its point: the eight-point star the boards
/// draw behind the page and in the corner of a hero card.
struct HalqahStarOutline: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let minX = rect.midX - side / 2
        let minY = rect.midY - side / 2
        let inset = side * 0.15
        var path = Path()
        // The upright square, 15% in from each edge.
        path.move(to: CGPoint(x: minX + inset, y: minY + inset))
        path.addLine(to: CGPoint(x: minX + side - inset, y: minY + inset))
        path.addLine(to: CGPoint(x: minX + side - inset, y: minY + side - inset))
        path.addLine(to: CGPoint(x: minX + inset, y: minY + side - inset))
        path.closeSubpath()
        // The square on its point, corner to corner.
        path.move(to: CGPoint(x: rect.midX, y: minY))
        path.addLine(to: CGPoint(x: minX + side, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: minY + side))
        path.addLine(to: CGPoint(x: minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

/// The star, turning very slowly; still under Reduce Motion.
struct HalqahTurningStar: View {
    var color: Color = DIColor.goldGlow
    var lineWidth: CGFloat = 1
    /// Seconds for one turn.
    var period: Double = 90
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HalqahStarOutline()
            .stroke(color, lineWidth: lineWidth)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: period).repeatForever(autoreverses: false)) {
                    turning = true
                }
            }
    }
}

/// The page's light, as the board draws it: a soft gold glow at the top and
/// the Silsila's star turning very slowly at the right edge. It sits behind
/// the page's content and takes no part in its layout.
struct HalqahPageDecor: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                RadialGradient(
                    colors: [HalqahInk.pageGlow, Color.clear],
                    center: .top,
                    startRadius: 0,
                    endRadius: max(geo.size.width, 1) * 0.8
                )
                .frame(width: geo.size.width, height: 320)
                .position(x: geo.size.width / 2, y: 100)
                HalqahTurningStar(color: DIColor.accent, lineWidth: 1.8, period: 180)
                    .frame(width: 520, height: 520)
                    .opacity(0.2)
                    .position(x: geo.size.width, y: 780)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
