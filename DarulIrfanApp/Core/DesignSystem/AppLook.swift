import SwiftUI

/// The app's themes (owner, 11 December 2026: "create attached designs as
/// themes selectable under More > Themes"). A theme is the layout of Today's
/// top and the ground of every page; Light, Dark and Auto stay a choice of
/// their own, under Appearance.
enum AppLook: String, CaseIterable, Identifiable, Sendable {
    /// The prayer on one card. The default (owner, 11 December 2026).
    case plainCard
    /// The same card with the painting of the Markaz.
    case markazCard
    /// The prayer open on the page, with the Silsila's verse above it.
    case emeraldVerse
    /// The prayer open on the page, without the verse.
    case emerald
    /// The look before themes: the painting across the page, the verse in
    /// its sky.
    case fullPicture

    static let standard: AppLook = .plainCard

    var id: String { rawValue }

    /// The theme's name: a key of the string catalogue.
    var title: String {
        switch self {
        case .markazCard: return "Markaz card"
        case .plainCard: return "Simple card"
        case .emeraldVerse: return "Emerald with verse"
        case .emerald: return "Emerald"
        case .fullPicture: return "Full picture"
        }
    }

    /// The prayer sits on a card of its own.
    var hasCard: Bool { self == .markazCard || self == .plainCard }
    /// Black pages with emerald at their top and on their cards at night
    /// (owner, 11 December 2026). The look before themes keeps its emerald.
    var blackNight: Bool { self != .fullPicture }
}

/// The theme chosen, kept on this phone. Read in a view's body, it draws the
/// view again when the choice changes.
@Observable
final class AppLookStore: @unchecked Sendable {
    static let shared = AppLookStore()
    static let key = "app.look"

    var look: AppLook {
        didSet { if look != oldValue { UserDefaults.standard.set(look.rawValue, forKey: Self.key) } }
    }

    init(defaults: UserDefaults = .standard) {
        look = defaults.string(forKey: Self.key).flatMap(AppLook.init(rawValue:)) ?? .standard
    }
}

// MARK: - Grounds and surfaces

extension Color {
    /// The colour in the themes, or the one the full picture keeps.
    static func inTheme(_ themed: Color, else plain: Color) -> Color {
        AppLookStore.shared.look == .fullPicture ? plain : themed
    }
}

/// The page's ground at night in the themes: emerald at the top, black under
/// it.
struct DIBlackGround: View {
    var body: some View {
        LinearGradient(
            stops: [
                .init(color: Color(hex: 0x04392E), location: 0),
                .init(color: Color(hex: 0x021C16), location: 0.28),
                .init(color: .black, location: 0.62)
            ],
            startPoint: .top, endPoint: .bottom)
    }
}

/// Today's ground in the themes: sandstone under the card by day, black under
/// it at night; or, with the prayer open on the page, gold at the top corner
/// over emerald going to black (cream by day).
struct TodayLookGround: View {
    let look: AppLook
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            AppLookGround(look: look)
            DIPatternTexture(tint: dark ? Color(hex: 0xE0B75F) : Color(hex: 0xFFF4DC), opacity: dark ? 0.07 : 0.30)
            GeometryReader { proxy in
                TodayTurningOctagram(size: 560, color: Color(hex: dark ? 0xFBCE54 : 0xA8854A), lineWidth: 2, period: 240)
                    .opacity(dark ? 0.07 : 0.14)
                    .position(x: proxy.size.width - 30, y: proxy.size.height * 0.85)
            }
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

}

/// A theme's ground, under every page of the app.
struct AppLookGround: View {
    let look: AppLook
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            if look.hasCard {
                if dark {
                    DIBlackGround()
                } else {
                    LinearGradient(colors: [Color(hex: 0xCDB48F), Color(hex: 0xDFCCAC)], startPoint: .top, endPoint: .bottom)
                }
            } else {
                LinearGradient(stops: Self.openStops(dark), startPoint: .top, endPoint: .bottom)
                RadialGradient(
                    colors: [Color(hex: dark ? 0x9A6A24 : 0xE0B75F).opacity(dark ? 0.75 : 0.45), .clear],
                    center: .topLeading, startRadius: 0, endRadius: 360)
            }
        }
    }

    private static func openStops(_ dark: Bool) -> [Gradient.Stop] {
        if dark {
            return [
                .init(color: Color(hex: 0x2C4B2C), location: 0),
                .init(color: Color(hex: 0x064A38), location: 0.36),
                .init(color: Color(hex: 0x02281F), location: 0.68),
                .init(color: .black, location: 1)
            ]
        }
        return [
            .init(color: Color(hex: 0xF8EAD0), location: 0),
            .init(color: Color(hex: 0xFAF3E6), location: 0.4),
            .init(color: Color(hex: 0xEFE3CF), location: 1)
        ]
    }
}

/// The card under Today's prayer: warm cream by day, emerald lit with gold
/// at its corner at night, in a gold edge.
struct TodayLookCard: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        shape
            .fill(LinearGradient(stops: Self.stops(dark), startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(shape.strokeBorder(
                LinearGradient(colors: [Color(hex: 0xF3D88E), Color(hex: 0xC6A253), Color(hex: 0xE9CE86)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1.2))
            .shadow(color: .black.opacity(dark ? 0.5 : 0.22), radius: 16, y: 10)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private static func stops(_ dark: Bool) -> [Gradient.Stop] {
        if dark {
            return [
                .init(color: Color(hex: 0x6B5524), location: 0),
                .init(color: Color(hex: 0x2B5034), location: 0.22),
                .init(color: Color(hex: 0x064A38), location: 0.5),
                .init(color: Color(hex: 0x033B2E), location: 1)
            ]
        }
        return [
            .init(color: Color(hex: 0xFCF4E8), location: 0),
            .init(color: Color(hex: 0xF9ECDD), location: 1)
        ]
    }
}

/// The gold rule with a star in its middle, above the prayer.
struct TodayStarRule: View {
    let color: Color

    var body: some View {
        HStack(spacing: 10) {
            LinearGradient(colors: [color.opacity(0), color], startPoint: .leading, endPoint: .trailing).frame(height: 1)
            Image(systemName: "sparkle").font(.system(size: 15, weight: .bold)).foregroundStyle(color)
            LinearGradient(colors: [color, color.opacity(0)], startPoint: .leading, endPoint: .trailing).frame(height: 1)
        }
        .padding(.horizontal, 44)
        .accessibilityHidden(true)
    }
}
