import SwiftUI

// The October 2026 redesign's light (parity-spec/redesign): slow aurora light
// in hero cards, rays of light behind the Zikr ayah, a band of gold passing
// over gilded Arabic, glossy tool orbs, and the glass panel every list and
// card sits on. Calm and slow; Reduce Motion stills all of it.

// MARK: - Aurora

/// Three soft, blurred blobs of light (emerald, gold, blue) drifting slowly
/// across a hero card. Sits behind the content, clipped by the card.
struct DIAuroraLayer: View {
    var intensity: Double = 1
    @State private var drift = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack {
                blob(Color(hex: 0x40D6A0), opacity: 0.55, size: width * 0.85)
                    .offset(x: drift ? width * 0.10 : -width * 0.30, y: drift ? -width * 0.05 : -width * 0.30)
                blob(DIColor.goldGlow, opacity: 0.40, size: width * 0.75)
                    .offset(x: drift ? width * 0.20 : width * 0.40, y: drift ? width * 0.10 : -width * 0.05)
                blob(Color(hex: 0x1A78A0), opacity: 0.30, size: width * 0.70)
                    .offset(x: drift ? -width * 0.15 : width * 0.05, y: drift ? width * 0.35 : width * 0.55)
            }
            .frame(width: width, height: geo.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 16).repeatForever(autoreverses: true)) {
                drift = true
            }
        }
    }

    private func blob(_ color: Color, opacity: Double, size: CGFloat) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [color.opacity(opacity * intensity), color.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: size / 2
                )
            )
            .frame(width: size, height: size)
            .blur(radius: 18)
    }
}

// MARK: - Hero surface

/// The emerald hero surface: a deep gradient with the aurora drifting over it
/// and the octagram watermark. Content goes on top in white and gold.
struct DIHeroBackground: View {
    var cornerRadius: CGFloat = 30

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color(hex: 0x0E8A60), Color(hex: 0x0B7250), Color(hex: 0x064B34), Color(hex: 0x03261A)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(
                DIAuroraLayer()
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
            )
            .shadow(color: Color(hex: 0x064B34).opacity(0.40), radius: 22, y: 14)
            .accessibilityHidden(true)
    }
}

// MARK: - Light rays

/// Slow rays of gold light turning behind a centred block, such as the ayah
/// at the head of the Zikr tab. Fades out towards its edges.
struct DILightRays: View {
    var color: Color = DIColor.goldGlow
    var opacity: Double = 0.18
    /// Where the rays start, within the frame: near the top for the Zikr
    /// ayah, the middle for My Day's ring.
    var center = UnitPoint(x: 0.5, y: 0.22)
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let side = max(geo.size.width, geo.size.height) * 1.6
            AngularGradient(gradient: Gradient(stops: rayStops), center: .center)
                .frame(width: side, height: side)
                .mask(
                    RadialGradient(
                        colors: [Color.black, Color.black.opacity(0)],
                        center: .center,
                        startRadius: side * 0.08,
                        endRadius: side * 0.45
                    )
                )
                .rotationEffect(.degrees(turning ? 360 : 0))
                .position(x: geo.size.width * center.x, y: geo.size.height * center.y)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 80).repeatForever(autoreverses: false)) {
                turning = true
            }
        }
    }

    /// Twelve narrow rays: clear, a soft peak of light, clear again.
    private var rayStops: [Gradient.Stop] {
        (0..<12).flatMap { index -> [Gradient.Stop] in
            let start = Double(index) / 12
            return [
                Gradient.Stop(color: color.opacity(0), location: start),
                Gradient.Stop(color: color.opacity(opacity), location: start + 1.0 / 48),
                Gradient.Stop(color: color.opacity(0), location: start + 2.0 / 48),
            ]
        }
    }
}

// MARK: - Gold light over text

/// A slow band of light passing over gilded text, like the ayah on the Zikr
/// tab. Slower and warmer than `diShimmer`.
private struct GoldTextShimmer: ViewModifier {
    var highlight: Color
    /// Seconds before the band's first pass.
    var delay: Double = 0.8
    @State private var phase: CGFloat = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            if !reduceMotion {
                // Move the gradient's paint, not a view beyond the text bounds.
                // A masked, offset view can still enlarge SwiftUI's AX frame.
                LinearGradient(
                    colors: [.clear, highlight.opacity(0.85), .clear],
                    startPoint: UnitPoint(x: phase * 1.4, y: 0.5),
                    endPoint: UnitPoint(x: phase * 1.4 + 0.35, y: 0.5)
                )
                .mask(content)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
                .onAppear {
                    withAnimation(.easeInOut(duration: 6.5).repeatForever(autoreverses: false).delay(delay)) {
                        phase = 1.2
                    }
                }
            }
        }
    }
}

extension View {
    /// A slow band of gold light passing over gilded text. `delay` holds
    /// back its first pass, so lines shown together need not move in step.
    func diGoldTextShimmer(highlight: Color = Color(hex: 0xFFF4CF), delay: Double = 0.8) -> some View {
        modifier(GoldTextShimmer(highlight: highlight, delay: delay))
    }

    /// The redesign's glass surface: material fill, a light edge and a soft
    /// shadow. Lists, tiles and cards sit on it.
    func diGlassPanel(cornerRadius: CGFloat = 26) -> some View {
        modifier(DINightGlass(cornerRadius: cornerRadius))
    }
}

/// The glass of lists, tiles and cards. By day the system's thin material,
/// as before; at night (D2) a white glass on the emerald ground: white 0.10
/// to 0.04 at 170 degrees, a 0.14 edge, a 0.16 highlight along the top and a
/// deeper shadow.
struct DINightGlass: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if AppLookStore.shared.look != .fullPicture {
            // The themes' card, as under Today's prayer: emerald lit at its
            // corner at night, warm cream by day, in a fine gold edge.
            let dark = colorScheme == .dark
            content
                .background(
                    shape
                        .fill(LinearGradient(
                            stops: dark
                                ? [.init(color: Color(hex: 0x2B5034), location: 0),
                                   .init(color: Color(hex: 0x064A38), location: 0.35),
                                   .init(color: Color(hex: 0x033B2E), location: 1)]
                                : [.init(color: Color(hex: 0xFCF4E8), location: 0),
                                   .init(color: Color(hex: 0xF9ECDD), location: 1)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        .shadow(color: Color.black.opacity(dark ? 0.40 : 0.12), radius: 14, y: 8)
                )
                .overlay(shape.strokeBorder(Color(hex: dark ? 0xE0B75F : 0xC6A253).opacity(dark ? 0.35 : 0.50), lineWidth: 1)
                    .allowsHitTesting(false))
        } else if colorScheme == .dark {
            content
                .background(
                    shape
                        .fill(LinearGradient(
                            colors: [Color.white.opacity(0.10), Color.white.opacity(0.04)],
                            startPoint: UnitPoint(x: 0.41, y: 0),
                            endPoint: UnitPoint(x: 0.59, y: 1)))
                        .shadow(color: Color.black.opacity(0.40), radius: 16, y: 10)
                )
                .overlay(shape.stroke(Color.white.opacity(0.14), lineWidth: 1))
                .overlay(alignment: .top) {
                    shape
                        .stroke(LinearGradient(
                            colors: [Color.white.opacity(0.16), .clear],
                            startPoint: .top, endPoint: .center), lineWidth: 1)
                        .allowsHitTesting(false)
                }
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.18), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.08), radius: 14, y: 8)
        }
    }
}

// MARK: - Tool orb

/// A glossy round tool button with its name under it (Today's tools). The
/// last one, "All tools", is gold.
struct DIToolOrb: View {
    let titleKey: LocalizedStringKey
    let systemImage: String
    var gold = false

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: systemImage)
                .diInterfaceFont(.title3, weight: .semibold)
                .foregroundStyle(gold ? DIColor.primaryDeep : Color.white)
                .frame(width: 56, height: 56)
                .background(
                    Circle().fill(
                        RadialGradient(
                            colors: gold
                                ? [Color(hex: 0xFFE9A8), Color(hex: 0xE0B75F), Color(hex: 0xB48A2C)]
                                : [Color(hex: 0x34B98A), Color(hex: 0x0B7250), Color(hex: 0x064B34)],
                            center: UnitPoint(x: 0.32, y: 0.26),
                            startRadius: 0,
                            endRadius: 40
                        )
                    )
                )
                .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 0.5))
                .shadow(color: (gold ? DIColor.accent : DIColor.primary).opacity(0.35), radius: 10, y: 6)
                .accessibilityHidden(true)
            Text(titleKey)
                .diInterfaceFont(.caption, weight: .semibold, wholeInkEvenWhenShrinking: true)
                .foregroundStyle(DIColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
