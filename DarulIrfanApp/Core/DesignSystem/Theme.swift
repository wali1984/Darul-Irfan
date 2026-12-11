import SwiftUI
import Combine
import UIKit

// Design language: reverent, classical, scholarly — derived from the
// naqshbandiaowaisiah.org identity. The site's chrome is warm CHARCOAL INK +
// GOLD/SANDSTONE + CREAM, with EMERALD reserved for the silsila seal (brand
// mark, primary actions). Sacred text gets a soft gold halo. Al-Murshid TV
// keeps its own crimson skin. All tokens adapt to light/dark and stay warm
// (never cold gray). See Docs/BRAND.md.

// MARK: - Colors

extension Color {
    fileprivate init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light)
        })
    }

    /// Hex initializer for fixed-canvas contexts (share cards, ornaments) that
    /// need explicit colors independent of the semantic tokens. Accepts 0xRRGGBB.
    init(hex: UInt32) {
        self.init(uiColor: UIColor(rgb: hex))
    }
}

private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255.0,
            green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
            blue: CGFloat(rgb & 0xFF) / 255.0,
            alpha: 1.0
        )
    }
}

/// Semantic color tokens. Use these — never raw hex — in feature code.
enum DIColor {
    /// Arabic quotations on paper: readable emerald in both appearances.
    static let scripture = Color(light: 0x064B34, dark: 0x86DAB4)
    /// Seal emerald; brand mark, primary actions, selected states.
    static let primary = Color(light: 0x0B7250, dark: 0x1E9068)
    /// Emerald text and icons on paper surfaces; separate from filled controls.
    /// Deeper by day in the themes, to read on their sandstone.
    static var actionForeground: Color { .inTheme(themedAction, else: plainAction) }
    private static let themedAction = Color(light: 0x064B34, dark: 0x86DAB4)
    private static let plainAction = Color(light: 0x0B7250, dark: 0x86DAB4)
    /// Forest emerald; seal ring, pressed states, gradients, hero fills.
    static let primaryDeep = Color(light: 0x064B34, dark: 0x0B6E4F)
    /// The site's true gold; highlights, dividers, current-prayer marker, accents.
    static let accent = Color(light: 0xC6A253, dark: 0xE0B75F)
    /// Warm cream app background (matches the site cream).
    /// In the themes sandstone under the cards (cream in the open ones) and
    /// black at night.
    static var background: Color {
        let look = AppLookStore.shared.look
        return look.hasCard ? cardBackground : look.blackNight ? openBackground : emeraldNightBackground
    }
    private static let cardBackground = Color(light: 0xD8C3A0, dark: 0x000000)
    private static let openBackground = Color(light: 0xF5EBD9, dark: 0x000000)
    private static let emeraldNightBackground = Color(light: 0xF2EFE7, dark: 0x05302A)
    /// Warm paper card surface.
    static var surface: Color { .inTheme(themedSurface, else: plainSurface) }
    private static let themedSurface = Color(light: 0xFCF4E8, dark: 0x08463A)
    private static let plainSurface = Color(light: 0xFCFAF3, dark: 0x08463A)
    /// Sandstone surface, for hero panels and elevated devotional cards.
    static var sandstone: Color { .inTheme(themedSandstone, else: plainSandstone) }
    private static let themedSandstone = Color(light: 0xF3E3C9, dark: 0x0A4A3D)
    private static let plainSandstone = Color(light: 0xEFE7D8, dark: 0x0A4A3D)
    /// Charcoal ink — the signature (never pure black).
    static let textPrimary = Color(light: 0x1D1C1C, dark: 0xF3EEE2)
    /// Warm taupe muted text.
    static var textMuted: Color { .inTheme(themedMuted, else: plainMuted) }
    private static let themedMuted = Color(light: 0x524A3E, dark: 0xB3C8BE)
    private static let plainMuted = Color(light: 0x6B6357, dark: 0xB3C8BE)
    /// Warm sand hairline borders and separators.
    static var border: Color { .inTheme(themedBorder, else: plainBorder) }
    private static let themedBorder = Color(light: 0xD8C29A, dark: 0x4A5A38)
    private static let plainBorder = Color(light: 0xE4D9C6, dark: 0x1C433D)
    /// Errors/destructive.
    static let danger = Color(light: 0xB3261E, dark: 0xE5695F)
    /// Al-Murshid TV sub-brand crimson (media/video section only).
    static let crimson = Color(light: 0xB01E1E, dark: 0xD84A46)
    /// The saffron-gold used for the halo/glow around sacred text.
    static let goldGlow = Color(hex: 0xFBCE54)
    /// Text/icons on top of `primary`/`primaryDeep`.
    static let onPrimary = Color(light: 0xFFFFFF, dark: 0xF3EEE2)
}

// MARK: - Spacing & radii

enum DISpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 16
    static let lg: CGFloat = 24
    static let xl: CGFloat = 32
}

enum DIRadius {
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 20
}

// MARK: - Typography

enum DIFont {
    /// Quran Arabic text in the bundled Amiri Quran Uthmanic face (OFL) for an
    /// authentic mushaf look, scaled with Dynamic Type. Uses the runtime-
    /// resolved font name (see AppFonts); falls back to system if unavailable.
    static func quranArabic(scale: Double = 1.0) -> Font {
        .custom(AppFonts.quranArabicName, size: 27 * scale, relativeTo: .title2)
    }

    /// Amiri Quran for the digits, brackets and dashes the mushaf face leaves
    /// blank. At this size its line is no taller than the mushaf face's and
    /// its digits match that face's own Urdu digits.
    static func mushafSigns(scale: Double) -> Font {
        .custom(AppFonts.generalArabicName, size: 27 * scale * 0.72, relativeTo: .title2)
    }

    /// Amiri Quran for an ayah's circle with its number inside: large enough
    /// for three digits to be read.
    static func mushafMarker(scale: Double) -> Font {
        .custom(AppFonts.generalArabicName, size: 27 * scale * 0.9, relativeTo: .title2)
    }

    /// Amiri Quran for a whole word with U+06DF, at the size of the words
    /// around it.
    static func mushafAmiriWord(scale: Double) -> Font {
        .custom(AppFonts.generalArabicName, size: 27 * scale, relativeTo: .title2)
    }

    /// The Urdu face for a word the mushaf face cannot draw, in the proportion
    /// the book reader gives Urdu prose and the Arabic quoted inside it.
    static func mushafUrduWord(scale: Double) -> Font {
        urduBody(scale: scale / 0.72)
    }

    /// Urdu body text, scaled with Dynamic Type: Jameel Noori Nastaleeq, as
    /// the rest of the app (owner, 11 December 2026), or the system face
    /// when the reader turned Nastaliq off (see `AppFonts.urduNastaliqName`).
    static func urduBody(scale: Double = 1.0) -> Font {
        if let nastaliq = AppFonts.urduNastaliqName {
            return .custom(nastaliq, size: AppFonts.interfaceUrduSize(17 * scale, face: nastaliq), relativeTo: .body)
        }
        return .system(size: UIFontMetrics(forTextStyle: .body).scaledValue(for: 19 * scale))
    }

    /// `urduBody(scale:)` for measuring its words.
    static func urduBodyUIFont(scale: Double, typeSize: DynamicTypeSize) -> UIFont {
        let metrics = UIFontMetrics(forTextStyle: .body)
        if let nastaliq = AppFonts.urduNastaliqName {
            let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
            let size = metrics.scaledValue(for: AppFonts.interfaceUrduSize(17 * scale, face: nastaliq), compatibleWith: traits)
            if let font = UIFont(name: nastaliq, size: size) { return font }
        }
        return .systemFont(ofSize: metrics.scaledValue(for: 19 * scale))
    }

    /// The salawat sign among words in `urduBody(scale:)`: the mushaf face,
    /// 1.25 times their size, growing with them at every text size.
    static func urduSalawat(scale: Double) -> Font {
        .custom(AppFonts.quranArabicName, size: urduWordSize * scale * 1.25, relativeTo: .body)
    }

    /// Amiri Quran for a word with U+06DF among words in `urduBody(scale:)`,
    /// at their size: no Urdu face has that sign.
    static func urduAmiriWord(scale: Double) -> Font {
        .custom(AppFonts.generalArabicName, size: urduWordSize * scale, relativeTo: .body)
    }

    /// The size `urduBody(scale:)` sets its words at.
    private static var urduWordSize: Double { AppFonts.urduNastaliqName == nil ? 19 : 17 }

    /// Section headings with a slightly bookish feel.
    static let heading = Font.system(.title2, design: .serif).weight(.semibold)
    static let subheading = Font.system(.headline, design: .serif)

    /// Large prayer countdown numerals.
    static let countdown = Font.system(size: 44, weight: .light, design: .rounded)
        .monospacedDigit()
}

// MARK: - Sacred-text glow

private struct GoldGlow: ViewModifier {
    var radius: CGFloat
    var opacity: Double
    func body(content: Content) -> some View {
        content.shadow(color: DIColor.goldGlow.opacity(opacity), radius: radius)
    }
}

extension View {
    /// The site's signature soft golden halo around devotional Nastaliq/Arabic
    /// text (mirrors `text-shadow: 0 0 25px #fbce54`). Use sparingly, only on
    /// sacred headings/verses.
    func diGoldGlow(radius: CGFloat = 12, opacity: Double = 0.55) -> some View {
        modifier(GoldGlow(radius: radius, opacity: opacity))
    }
}

// MARK: - The anchoring verse (Qur'an 13:28) — the app's spiritual signature

enum DIBrand {
    /// اَلَا بِذِکْرِ اللّٰہِ تَطْمَئِنُّ الْقُلُوْبُ — used on splash/home headers.
    static let anchorVerseArabic = "اَلَا بِذِكْرِ اللّٰهِ تَطْمَئِنُّ الْقُلُوْبُ"
    /// 13:28 in the Silsila's Akram-ut-Tarajum (English), the app's only translation source.
    static let anchorVerseEnglish = "Remember! Only in Allah’s Zikr do hearts find satisfaction."
    /// The same words of 13:28 in the Silsila's Akram-ut-Tarajum (Urdu). A
    /// test checks both against the bundled translation.
    static let anchorVerseUrdu = "یاد رکھو! اللہ کے ذکر سے ہی دل اطمینان پاتے ہیں۔"

    /// True when `locale` reads Urdu, so the anchor verse shows its Urdu translation.
    static func readsUrdu(_ locale: Locale) -> Bool {
        locale.language.languageCode?.identifier == "ur"
    }
    static var anchorVerseReference: String { String(localized: "Qur'an 13:28") }
    /// Site tagline, used as an onboarding/subtitle line.
    static let tagline = "Exploring the Treasures of the Heart"
    static let wordmark = "Darul Irfan"
}

// MARK: - Theme application

extension AppTheme {
    var colorScheme: ColorScheme? {
        switch self {
        case .automatic: return nil
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}


/// Applies the appearance. Auto follows the prayer (`PrayerTheme`): dark in
/// Fajr, Maghrib and Isha, light from sunrise to Maghrib, from the app's own
/// prayer times for the place; without them, astronomical sunrise and
/// sunset as before. System follows the phone; Light and Dark stay as chosen.
struct LocalTimeThemeModifier: ViewModifier {
    let theme: AppTheme
    let place: PlaceCoordinate?
    var preferences = PrayerCalculationPreferences()
    @State private var now = Date()
    @Environment(\.scenePhase) private var scenePhase
    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var automaticScheme: ColorScheme? {
        PrayerTheme.automaticScheme(at: now, place: place, preferences: preferences)
    }

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(theme == .automatic ? automaticScheme : theme.colorScheme)
            .onReceive(clock) { date in if theme == .automatic { now = date } }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in now = Date() }
            .onChange(of: scenePhase) { _, phase in if phase == .active { now = Date() } }
            .onChange(of: theme) { _, _ in now = Date() }
    }
}
