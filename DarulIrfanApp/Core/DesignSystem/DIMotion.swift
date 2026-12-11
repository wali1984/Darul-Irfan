import SwiftUI
import UIKit

// Tasteful motion that makes cards feel like living panels: spring press
// feedback, staggered appear, a slow breathing glow, and a gold shimmer sweep.
// Reverent, never noisy — respects Reduce Motion.

// MARK: - Press feedback

/// Cards/rows that scale and soften slightly when pressed, with a spring.
struct DIPressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Appear animation

private struct DIAppear: ViewModifier {
    let delay: Double
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 16)
            .onAppear {
                guard !shown else { return }
                if reduceMotion { shown = true; return }
                // Long lists must not leave later rows invisible for seconds.
                let boundedDelay = delay.isFinite ? min(max(delay, 0), 0.4) : 0
                withAnimation(.spring(response: 0.55, dampingFraction: 0.85).delay(boundedDelay)) {
                    shown = true
                }
            }
            .onChange(of: reduceMotion) { _, reduced in
                if reduced {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { shown = true }
                }
            }
    }
}

extension View {
    /// Springs the view up into place on appear, with an optional stagger delay.
    func diAppear(delay: Double = 0) -> some View { modifier(DIAppear(delay: delay)) }
}

// MARK: - Breathing glow

private struct BreathingGlow: ViewModifier {
    var color: Color
    var maxRadius: CGFloat
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        // Keep the content's identity stable when the accessibility preference
        // changes, so a decorative effect cannot reset controls or navigation.
        content
            .shadow(color: color.opacity(!reduceMotion && on ? 0.6 : 0.25),
                    radius: !reduceMotion && on ? maxRadius : maxRadius * 0.5)
            .animation(reduceMotion ? nil : .easeInOut(duration: 2.6).repeatForever(autoreverses: true), value: on)
            .onAppear { on = !reduceMotion }
            .onChange(of: reduceMotion) { _, reduced in on = !reduced }
    }
}

extension View {
    /// A soft, slow pulsing glow — used on the seal and the next-prayer focal.
    func diBreathingGlow(color: Color = DIColor.goldGlow, maxRadius: CGFloat = 22) -> some View {
        modifier(BreathingGlow(color: color, maxRadius: maxRadius))
    }
}

// MARK: - Gold shimmer sweep

private struct Shimmer: ViewModifier {
    @State private var phase: CGFloat = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay(
            GeometryReader { geo in
                if !reduceMotion {
                    LinearGradient(
                        colors: [.clear, Color.white.opacity(0.35), .clear],
                        startPoint: .leading, endPoint: .trailing
                    )
                    .frame(width: geo.size.width * 0.5)
                    .offset(x: phase * geo.size.width * 1.5)
                    .onAppear {
                        withAnimation(.linear(duration: 2.4).repeatForever(autoreverses: false).delay(0.6)) {
                            phase = 1.2
                        }
                    }
                }
            }
            .mask(content)
            .allowsHitTesting(false)
        )
    }
}

extension View {
    /// A slow gold/white shimmer sweep across gilded elements.
    func diShimmer() -> some View { modifier(Shimmer()) }
}

// MARK: - Haptics

enum DIHaptics {
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

// MARK: - Steady turning

/// Turns an ornament at an even pace. The turn is one endless animation of
/// its own, started once; every other animation of the page (the prayer
/// card's spring, a theme or day-to-night change) is kept off it, so it can
/// never be caught up in one and spin wildly (owner, 11 December 2026: the
/// squares behind the prayer times sometimes raced until the app was started
/// again). The system animates it, as before: an angle redrawn from the clock
/// at every frame doubled the work on the Zikr page (measured 11 December
/// 2026 on the iPhone 17 simulator: 24% of a core against 13%) and warmed the
/// phone. Still under Reduce Motion, and while `active` is false.
private struct DISteadyTurn: ViewModifier {
    let period: Double
    let active: Bool
    /// Where it stands still, and where each turn starts.
    let start: Double
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var on: Bool { turning && active && !reduceMotion }

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(start + (on ? 360 : 0)))
            .animation(on ? .linear(duration: max(period, 1)).repeatForever(autoreverses: false) : nil, value: on)
            // Applied first, from the page down: whatever animation the page
            // is running stops here, and only the turn's own reaches it.
            .transaction { $0.animation = nil }
            .onAppear { turning = true }
            .onDisappear { turning = false }
    }
}

enum DISteadyAngle {
    /// 0 up to 360 over each `period` seconds of the clock.
    static func degrees(at date: Date, period: Double) -> Double {
        guard period > 0 else { return 0 }
        let into = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
        return (into < 0 ? into + period : into) / period * 360
    }
}

extension View {
    /// One turn every `period` seconds, for ever, and never faster.
    func diSteadyTurn(period: Double, active: Bool = true, start: Double = 0) -> some View {
        modifier(DISteadyTurn(period: period, active: active, start: start))
    }
}
