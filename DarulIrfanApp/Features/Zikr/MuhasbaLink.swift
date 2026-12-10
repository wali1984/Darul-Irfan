import SwiftUI

/// Self-accountability (Muhasba): My Day, from the Zikr tab, just under the
/// Chain of Transmission (owner's list of 9 December 2026, item 5). It opens
/// in the tab's own stack; a practice card there that leads to the Zikr tab's
/// own live card (Online Zikr) brings the tab back to its top, as from Today.
///
/// The Chain of Transmission's gold glass entry (`ZikrGoldEntry`), with a
/// checklist that marks itself on the orb in place of the Silsila's seal
/// (owner, 10 December 2026: "Change self accountability icon to something
/// else but animated and the card background color and animations coloring
/// scheme like chain of transmission").
@MainActor
struct MuhasbaLink: View {
    let dependencies: AppDependencies
    let appState: AppState

    var body: some View {
        ZikrGoldEntry(
            titleKey: "Self-accountability (Muhasba)",
            subtitleKey: "Your practices · Your goals · Your day"
        ) {
            MuhasbaChecklistGlyph()
        } destination: {
            MyDayView(dependencies: dependencies, appState: appState)
        }
        .accessibilityIdentifier("muhasba-entry")
    }
}

/// The checklist on Self-accountability's orb, drawn: three rows, each a
/// check mark and a short line after it, in deep emerald (#064B34) with round
/// ends. The check marks draw themselves in turn, stay, fade out together and
/// are drawn again (`MuhasbaChecklistMotion`); the lines stay. Under Reduce
/// Motion the three are drawn and still; while the app is not in front it
/// rests. Hidden from VoiceOver: the card reads as one button with its words.
struct MuhasbaChecklistGlyph: View {
    /// The side of its square: the seal's on the Chain of Transmission's orb.
    var side: CGFloat = 32
    /// When it came on screen: each visit starts with the marks to draw.
    @State private var appeared = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private static let ink = Color(hex: 0x064B34)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || scenePhase != .active)) { timeline in
            let checks = MuhasbaChecklistMotion.checks(
                at: timeline.date.timeIntervalSince(appeared),
                reduceMotion: reduceMotion
            )
            Canvas { context, area in
                let square = CGRect(origin: .zero, size: area)
                let stroke = StrokeStyle(
                    lineWidth: area.width * MuhasbaChecklist.lineWeight,
                    lineCap: .round,
                    lineJoin: .round
                )
                for row in MuhasbaChecklist.rowCentres.indices {
                    context.stroke(MuhasbaChecklist.line(row, in: square), with: .color(Self.ink), style: stroke)
                    guard row < checks.count, checks[row].drawn > 0, checks[row].opacity > 0 else { continue }
                    var mark = context
                    mark.opacity = checks[row].opacity
                    mark.stroke(
                        MuhasbaChecklist.check(row, in: square).trimmedPath(from: 0, to: checks[row].drawn),
                        with: .color(Self.ink),
                        style: stroke
                    )
                }
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
        .onAppear { appeared = Date() }
    }
}

/// The checklist's drawing in its square: three rows down it, each a check
/// mark (a short stroke down to its foot, then a longer one up) and a short
/// line after it, filling the orb as the Silsila's seal does.
enum MuhasbaChecklist {
    /// The rows' heights, as parts of the square's side from its top.
    static let rowCentres: [CGFloat] = [0.25, 0.5, 0.75]
    /// The strokes' weight, as a part of the side: 2.4 pt on the 32 pt
    /// square, so that it reads at the orb's size.
    static let lineWeight: CGFloat = 0.075

    /// Row `row`'s check mark in `square`, from its left end, the way a hand
    /// marks one.
    static func check(_ row: Int, in square: CGRect) -> Path {
        let y = centre(row)
        var path = Path()
        path.move(to: point(0.13, y, in: square))
        path.addLine(to: point(0.225, y + 0.08, in: square))
        path.addLine(to: point(0.37, y - 0.09, in: square))
        return path
    }

    /// Row `row`'s short line, after its check mark.
    static func line(_ row: Int, in square: CGRect) -> Path {
        let y = centre(row)
        var path = Path()
        path.move(to: point(0.5, y, in: square))
        path.addLine(to: point(0.87, y, in: square))
        return path
    }

    private static func centre(_ row: Int) -> CGFloat {
        rowCentres[min(max(row, 0), rowCentres.count - 1)]
    }

    private static func point(_ x: CGFloat, _ y: CGFloat, in square: CGRect) -> CGPoint {
        CGPoint(x: square.minX + x * square.width, y: square.minY + y * square.height)
    }
}

/// The checklist's motion, in seconds, one cycle every `cycle`: the three
/// check marks draw in turn, each over `stroke` and `stagger` after the one
/// above it, easing in and out; all three stay drawn `hold`; then they fade
/// out together over `fade` and rest until the cycle starts again. The lines
/// never move.
enum MuhasbaChecklistMotion {
    static let marks = 3
    static let stroke = 0.4
    static let stagger = 0.25
    static let hold = 1.6
    static let fade = 0.4
    static let cycle = 3.5

    /// When the last check mark is drawn: 0.9 s into the cycle.
    static var allDrawn: Double { stagger * Double(marks - 1) + stroke }
    /// When the three begin to fade: 2.5 s in. They are gone 0.4 s later.
    static var fadeStart: Double { allDrawn + hold }

    /// One check mark at a moment: how much of it is drawn, 0 to 1 along
    /// its stroke, and how strongly it shows, 0 to 1.
    struct Check: Equatable {
        let drawn: Double
        let opacity: Double
    }

    /// The three check marks `time` seconds into the motion, top row first.
    /// A time past the cycle is taken into it; a time before the start is
    /// the start. Under Reduce Motion all three are drawn and still.
    static func checks(at time: Double, reduceMotion: Bool = false) -> [Check] {
        guard !reduceMotion else {
            return Array(repeating: Check(drawn: 1, opacity: 1), count: marks)
        }
        let moment = time.isFinite ? max(0, time).truncatingRemainder(dividingBy: cycle) : 0
        let opacity = moment <= fadeStart ? 1 : max(0, 1 - (moment - fadeStart) / fade)
        return (0..<marks).map { index in
            let progress = min(max((moment - Double(index) * stagger) / stroke, 0), 1)
            return Check(drawn: progress * progress * (3 - 2 * progress), opacity: opacity)
        }
    }
}
