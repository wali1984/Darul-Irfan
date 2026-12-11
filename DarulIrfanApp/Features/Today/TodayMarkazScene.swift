import SwiftUI

// The Markaz look (owner, 10 and 11 December 2026): Today and More open on a
// painting of the Markaz that follows the prayer (`PrayerTheme.Period`), the
// page's ground carrying its colours on. Decorative only: hidden from
// VoiceOver, never in the way of a tap, and still under Reduce Motion.

// MARK: - Inks

/// The colours of Today's top, open on the scene: white and gold at night,
/// deep emerald and dark gold by day.
struct TodaySceneInk {
    let dark: Bool

    init(_ scheme: ColorScheme) { dark = scheme == .dark }

    /// Main text: the prayer, its countdown.
    var ink: Color { dark ? .white : Color(hex: 0x0B3D2C) }
    /// Text set back a step.
    var soft: Color { dark ? Color.white.opacity(0.80) : Color(hex: 0x5E574B) }
    /// Times and small gold marks.
    var gold: Color { dark ? Color(hex: 0xE9CE86) : Color(hex: 0x8A6518) }
    /// The brighter gold of the half mark and the lit prayer.
    var goldHi: Color { dark ? Color(hex: 0xFFE3A0) : Color(hex: 0xB8913F) }
    /// DARUL IRFAN.
    var word: Color { dark ? Color(hex: 0xFFE3A0) : Color(hex: 0xA27A22) }
    /// A line's track.
    var track: Color { dark ? Color.white.opacity(0.16) : Color(hex: 0x0B7250).opacity(0.16) }
    /// A line's fill.
    var fill: Color { dark ? Color(hex: 0xE9CE86) : Color(hex: 0xC6A253) }
    /// The glow at a line's tip.
    var tip: Color { dark ? Color(hex: 0xFBCE54).opacity(0.95) : Color(hex: 0xE0B75F).opacity(0.95) }
    /// The node under a prayer's mark on the strip.
    var node: Color { dark ? Color(hex: 0x0A4A3C) : Color(hex: 0xF6EEDA) }
    /// The glass of pills and round buttons on the scene.
    var glassFill: Color { dark ? Color.white.opacity(0.12) : Color.white.opacity(0.72) }
    var glassEdge: Color { dark ? Color.white.opacity(0.22) : Color.white.opacity(0.95) }
    /// The ink of a pill's second word (the temperature).
    var pillAccent: Color { dark ? Color(hex: 0xFFE3A0) : Color(hex: 0x7A5A14) }
    /// The halo of the gold octagrams behind the prayer.
    var patternInk: Color { dark ? Color(hex: 0xFBCE54) : Color(hex: 0xC6A253) }
}

/// The sky verse's colour follows the painting it sits on: soft gold with a
/// gold glow on a night painting, deep emerald with a white glow by day.
struct TodaySkyVerseStyle {
    let night: Bool
    var color: Color { night ? Color(hex: 0xF5D98A) : Color(hex: 0x0A5C40) }
    var glow: Color { night ? Color(hex: 0xFBCE54).opacity(0.55) : Color(hex: 0xFFF6DE).opacity(0.95) }
    var shade: Color { night ? Color.black.opacity(0.55) : Color.white.opacity(0.9) }
    var highlight: Color { night ? Color(hex: 0xFFF7DA) : Color(hex: 0x3FC596) }
}

// MARK: - The painting

/// One painting of the Markaz, drawn the width it is given, with its slow
/// Ken Burns drift toward the lit doorway, the doorway's lamp breathing,
/// stars over a night painting and the low sun's glow in the Morning one.
struct TodayMarkazPainting: View {
    let period: PrayerTheme.Period
    var kenBurns = true

    /// The painting's own shape after the crop (805 by 344).
    static let aspect: CGFloat = 805.0 / 344.0
    /// The lit doorway in the painting (408, 214 of the 805 by 350 original,
    /// 4 px cropped at the top).
    static let lamp = UnitPoint(x: 408.0 / 805.0, y: 210.0 / 344.0)
    /// The Morning sun's glow (owner, D6).
    static let sun = UnitPoint(x: 0.22, y: 0.405)
    /// The stars of a night painting, from the approved mock (402 pt wide
    /// page, the painting 412 wide from x -5 and 176 tall from y 176).
    static let stars: [UnitPoint] = [
        (38, 196), (92, 226), (150, 190), (322, 200), (360, 244), (262, 186), (204, 222), (66, 262), (384, 190)
    ].map { UnitPoint(x: (CGFloat($0.0) + 5) / 412, y: (CGFloat($0.1) - 176) / 176) }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drifting = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                Image(period.paintingName)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(drifting && kenBurns && !reduceMotion ? 1.07 : 1, anchor: Self.lamp)
                TodaySceneGlow(color: Color(hex: 0xFFD27A), width: 68, height: 60, low: 0.6, period: 3.4)
                    .position(x: size.width * Self.lamp.x, y: size.height * Self.lamp.y)
                if period == .morning {
                    TodaySceneGlow(color: Color(hex: 0xFFE2A8), width: 120, height: 104, low: 0.45, period: 6)
                        .position(x: size.width * Self.sun.x, y: size.height * Self.sun.y)
                }
                if period.isNight {
                    ForEach(Self.stars.indices, id: \.self) { index in
                        TodaySceneStar(delay: Double(index) * 0.7)
                            .position(x: size.width * Self.stars[index].x, y: size.height * Self.stars[index].y)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .aspectRatio(Self.aspect, contentMode: .fit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { startDrift() }
        .onChange(of: reduceMotion) { _, _ in startDrift() }
    }

    private func startDrift() {
        guard kenBurns, !reduceMotion else { drifting = false; return }
        withAnimation(.easeInOut(duration: 24).repeatForever(autoreverses: true)) { drifting = true }
    }
}

/// A soft round glow that breathes between `low` and full.
struct TodaySceneGlow: View {
    let color: Color
    let width: CGFloat
    let height: CGFloat
    var low: Double = 0.6
    var period: Double = 3.4

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bright = false

    var body: some View {
        Ellipse()
            .fill(RadialGradient(colors: [color.opacity(0.85), color.opacity(0.35), color.opacity(0)],
                                 center: .center, startRadius: 0, endRadius: max(width, height) / 2))
            .frame(width: width, height: height)
            .blendMode(.screen)
            .opacity(reduceMotion ? (1 + low) / 2 : (bright ? 1 : low))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: period).repeatForever(autoreverses: true)) { bright = true }
            }
    }
}

/// A star of 2 pt that twinkles every 3.2 s.
struct TodaySceneStar: View {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lit = false

    var body: some View {
        Circle()
            .fill(Color(hex: 0xFFF4CF))
            .frame(width: 2, height: 2)
            .shadow(color: Color(hex: 0xFFF4CF).opacity(0.8), radius: 2)
            .opacity(reduceMotion ? 0.8 : (lit ? 1 : 0.25))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true).delay(delay)) { lit = true }
            }
    }
}

// MARK: - The ground

/// The colours above and under each painting (approved mock "SC"): a band
/// behind Today's top that carries the painting's sky up to the top of the
/// screen and its ground on under it, fading into the page's ground.
struct TodaySceneBand: View {
    let period: PrayerTheme.Period
    /// Where the painting starts in the band's own frame, and its height.
    let paintingTop: CGFloat
    let paintingHeight: CGFloat
    /// How far the band runs above the top (pull to refresh, the safe area).
    static let reach: CGFloat = 600
    /// How far under the painting the band fades into the page.
    static let fade: CGFloat = 140

    @Environment(\.colorScheme) private var colorScheme

    static func colours(of period: PrayerTheme.Period) -> (top: UInt32, under: UInt32) {
        switch period {
        case .fajr: return (0x012E29, 0x023A33)
        case .morning: return (0xFBEBDD, 0xF7ECDA)
        case .dhuhr: return (0xF8ECD4, 0xF3EAD4)
        case .asr: return (0xF9E7C7, 0xF6EAD0)
        case .maghrib: return (0x03403F, 0x023A33)
        case .isha: return (0x012F2C, 0x023A33)
        }
    }

    var body: some View {
        let dark = colorScheme == .dark
        // A painting of the other tone than the page (a choice of Light or
        // Dark in Appearance): the page's own colours above and under it.
        let matches = period.isNight == dark
        let pair = Self.colours(of: period)
        let base = dark ? Color(hex: 0x023A33) : Color(hex: 0xF4EEE0)
        let top = matches ? Color(hex: pair.top) : base
        let under = matches ? Color(hex: pair.under) : base
        let height = Self.reach + max(paintingTop, 0) + paintingHeight + Self.fade
        let at: (CGFloat) -> CGFloat = { min(1, max(0, $0 / height)) }
        LinearGradient(
            stops: [
                .init(color: top, location: 0),
                .init(color: top, location: at(Self.reach + paintingTop + paintingHeight * 0.2)),
                .init(color: under, location: at(Self.reach + paintingTop + paintingHeight)),
                .init(color: under.opacity(0), location: 1)
            ],
            startPoint: .top, endPoint: .bottom)
            .frame(height: height)
            .offset(y: -Self.reach)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The page's ground under Today: the Day or Night ground, the drifting
/// aurora, and a large gold octagram turning low on the page.
struct TodayMarkazGround: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        GeometryReader { proxy in
            let height = max(proxy.size.height, 1)
            ZStack(alignment: .topLeading) {
                LinearGradient(
                    stops: [
                        .init(color: dark ? Color(hex: 0x023A33) : Color(hex: 0xF4EEE0), location: 0),
                        .init(color: dark ? Color(hex: 0x05302A) : Color(hex: 0xF4EEE0), location: min(0.95, 600 / height)),
                        .init(color: dark ? Color(hex: 0x072822) : Color(hex: 0xF2EFE7), location: 1)
                    ],
                    startPoint: .top, endPoint: .bottom)
                DIPatternTexture(tint: DIColor.accent, opacity: 0.04)
                TodayGroundAurora(dark: dark)
                TodayTurningOctagram(size: 560, color: dark ? Color(hex: 0xFBCE54) : Color(hex: 0xC6A253),
                                     lineWidth: 2, period: 240)
                    .opacity(dark ? 0.07 : 0.16)
                    .frame(width: 560, height: 560)
                    .position(x: proxy.size.width + 250 - 280, y: 600 + 280)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The page's aurora: three soft blobs at night (emerald, gold, blue), two
/// by day (gold, emerald), drifting over 16 s.
struct TodayGroundAurora: View {
    let dark: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let shift: CGFloat = drift ? 24 : -24
            ZStack(alignment: .topLeading) {
                if dark {
                    blob(Color(hex: 0x40D6A0), 0.30, 320, 300).position(x: -120 + 160 + shift, y: -120 + 150)
                    blob(Color(hex: 0xFBCE54), 0.20, 300, 300).position(x: width + 120 - 150 - shift, y: -60 + 150)
                    blob(Color(hex: 0x1A78A0), 0.22, 300, 300).position(x: 40 + 150 + shift, y: 500 + 150)
                } else {
                    blob(Color(hex: 0xFBCE54), 0.30, 340, 260).position(x: -120 + 170 + shift, y: -120 + 130)
                    blob(Color(hex: 0x40D6A0), 0.20, 320, 300).position(x: width + 130 - 160 - shift, y: 500 + 150)
                }
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 16).repeatForever(autoreverses: true)) { drift = true }
        }
    }

    private func blob(_ color: Color, _ alpha: Double, _ width: CGFloat, _ height: CGFloat) -> some View {
        Ellipse()
            .fill(RadialGradient(colors: [color.opacity(alpha), color.opacity(0)], center: .center,
                                 startRadius: 0, endRadius: max(width, height) * 0.35))
            .frame(width: width, height: height)
            .blur(radius: 22)
    }
}

// MARK: - Glass round button and pill

/// A round glass button on the scene, 40 pt.
struct TodayGlassCircle<Label: View>: View {
    let ink: TodaySceneInk
    var size: CGFloat = 40
    @ViewBuilder var label: () -> Label

    var body: some View {
        // Cream in the themes, by day and night; glass in the full picture.
        let solid = AppLookStore.shared.look != .fullPicture
        label()
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(solid ? Color(hex: 0x0B3D2C) : ink.ink)
            .frame(width: size, height: size)
            .background(Circle().fill(solid ? Color(hex: 0xFBF6EC) : ink.glassFill))
            .background(Circle().fill(.ultraThinMaterial).opacity(ink.dark ? 0.35 : 0.6))
            .overlay(Circle().stroke(ink.glassEdge, lineWidth: 1))
            .shadow(color: Color.black.opacity(ink.dark ? 0.25 : 0.08), radius: 8, y: 4)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Circle())
    }
}

// MARK: - Which painting

extension PrayerTheme {
    /// The painting at `now` for the person's place, or the fallback for the
    /// page's tone when the times cannot be read.
    static func scenePeriod(at now: Date, place: PlaceCoordinate?, preferences: PrayerCalculationPreferences,
                            dark: Bool) -> Period {
        guard let place,
              let found = PrayerTheme.period(at: now, place: place, preferences: preferences,
                                             calculator: PrayerCalculationService())
        else { return .fallback(dark: dark) }
        return found
    }
}
