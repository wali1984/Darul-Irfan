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

/// Turns an ornament at an even pace, its angle read from the clock at every
/// frame. An endless `withAnimation` rotation could be caught up in another
/// animation of the page it stands on (the prayer card's spring, a theme or
/// day-to-night change) and then spin wildly until the app was started again
/// (owner, 11 December 2026); an angle that is only the time of day cannot.
/// Still under Reduce Motion, and while `active` is false.
private struct DISteadyTurn: ViewModifier {
    let period: Double
    let active: Bool
    /// Where it stands still, and where each turn starts.
    let start: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if active && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                content
                    .rotationEffect(.degrees(start + DISteadyAngle.degrees(at: context.date, period: period)))
                    .transaction { $0.animation = nil }
            }
        } else {
            content.rotationEffect(.degrees(start))
        }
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
