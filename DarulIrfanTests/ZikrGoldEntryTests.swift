import CoreGraphics
import Foundation
import SwiftUI
import XCTest
@testable import DarulIrfan

/// The owner's word of 10 December 2026 on the Zikr tab: "Change self
/// accountability icon to something else but animated and the card
/// background color and animations coloring scheme like chain of
/// transmission". Self-accountability (Muhasba) and the Chain of
/// Transmission are one gold entry (`ZikrGoldEntry`), and
/// Self-accountability's orb carries a checklist that marks itself
/// (`MuhasbaChecklist`, `MuhasbaChecklistMotion`).
final class ZikrGoldEntryTests: XCTestCase {

    // MARK: - The checklist's motion

    /// The timings: each check mark over 0.4 s, 0.25 s after the one above
    /// it; all three held 1.6 s, then faded together over 0.4 s; a cycle of
    /// 3.5 s.
    func testTheTimings() {
        XCTAssertEqual(MuhasbaChecklistMotion.marks, 3)
        XCTAssertEqual(MuhasbaChecklistMotion.stroke, 0.4, accuracy: 1e-12)
        XCTAssertEqual(MuhasbaChecklistMotion.stagger, 0.25, accuracy: 1e-12)
        XCTAssertEqual(MuhasbaChecklistMotion.hold, 1.6, accuracy: 1e-12)
        XCTAssertEqual(MuhasbaChecklistMotion.fade, 0.4, accuracy: 1e-12)
        XCTAssertEqual(MuhasbaChecklistMotion.cycle, 3.5, accuracy: 1e-12)
        XCTAssertEqual(MuhasbaChecklistMotion.allDrawn, 0.9, accuracy: 1e-9)
        XCTAssertEqual(MuhasbaChecklistMotion.fadeStart, 2.5, accuracy: 1e-9)
        XCTAssertLessThan(
            MuhasbaChecklistMotion.fadeStart + MuhasbaChecklistMotion.fade, MuhasbaChecklistMotion.cycle,
            "The marks are gone before the cycle starts again"
        )
    }

    /// The three draw one after another: each starts 0.25 s after the one
    /// above it, is half drawn at the middle of its 0.4 s and whole at its
    /// end, and only grows while it draws.
    func testTheChecksDrawInTurn() {
        assertChecks(at: 0, drawn: [0, 0, 0], opacity: 1)
        assertChecks(at: 0.2, drawn: [0.5, 0, 0], opacity: 1)
        assertChecks(at: 0.45, drawn: [1, 0.5, 0], opacity: 1)
        assertChecks(at: 0.7, drawn: [1, 1, 0.5], opacity: 1)
        assertChecks(at: 0.9, drawn: [1, 1, 1], opacity: 1)

        // At 0.4 s the first is whole, the second has begun and the third
        // has not.
        let early = MuhasbaChecklistMotion.checks(at: 0.4)
        XCTAssertEqual(early[0].drawn, 1, accuracy: 1e-9)
        XCTAssertGreaterThan(early[1].drawn, 0)
        XCTAssertLessThan(early[1].drawn, 0.5)
        XCTAssertEqual(early[2].drawn, 0, accuracy: 1e-9)

        var last = MuhasbaChecklistMotion.checks(at: 0)
        for step in 1...90 {
            let now = MuhasbaChecklistMotion.checks(at: Double(step) / 100)
            for (row, (before, after)) in zip(last, now).enumerated() {
                XCTAssertGreaterThanOrEqual(after.drawn, before.drawn, "Check \(row + 1) at \(Double(step) / 100) s")
                XCTAssertEqual(after.opacity, 1, accuracy: 1e-9, "Check \(row + 1) at \(Double(step) / 100) s")
            }
            last = now
        }
    }

    /// All three stay drawn 1.6 s, then fade out together over 0.4 s, and
    /// rest unseen until the cycle starts again.
    func testTheChecksStayThenFadeTogether() {
        assertChecks(at: 1.7, drawn: [1, 1, 1], opacity: 1)
        assertChecks(at: 2.5, drawn: [1, 1, 1], opacity: 1)
        assertChecks(at: 2.6, drawn: [1, 1, 1], opacity: 0.75)
        assertChecks(at: 2.7, drawn: [1, 1, 1], opacity: 0.5)
        assertChecks(at: 2.9, drawn: [1, 1, 1], opacity: 0)
        assertChecks(at: 3.2, drawn: [1, 1, 1], opacity: 0)
    }

    /// Every 3.5 s the cycle starts again as it began; a time before the
    /// start is the start.
    func testTheCycleRepeats() {
        assertChecks(at: 3.5, drawn: [0, 0, 0], opacity: 1)
        assertChecks(at: 3.95, drawn: [1, 0.5, 0], opacity: 1)
        assertChecks(at: -1, drawn: [0, 0, 0], opacity: 1)
        for time in [0.0, 0.2, 0.45, 0.7, 1.2, 2.6, 2.75, 3.2] {
            let first = MuhasbaChecklistMotion.checks(at: time)
            for later in [time + 3.5, time + 7, time + 35] {
                let again = MuhasbaChecklistMotion.checks(at: later)
                XCTAssertEqual(again.count, first.count)
                for (a, b) in zip(first, again) {
                    XCTAssertEqual(a.drawn, b.drawn, accuracy: 1e-9, "\(time) s and \(later) s")
                    XCTAssertEqual(a.opacity, b.opacity, accuracy: 1e-9, "\(time) s and \(later) s")
                }
            }
        }
    }

    /// Under Reduce Motion the three are drawn and still, whatever the time.
    func testReduceMotionDrawsTheThreeStill() {
        let still = Array(repeating: MuhasbaChecklistMotion.Check(drawn: 1, opacity: 1), count: 3)
        for time in [0, 0.1, 0.45, 2.7, 3.2, 3.5, 100.25, -1] {
            XCTAssertEqual(MuhasbaChecklistMotion.checks(at: time, reduceMotion: true), still, "\(time) s")
        }
    }

    // MARK: - The checklist's drawing

    /// Three rows down the orb, each a check mark (down to its foot, then up
    /// past its start) and a level line after it; every point, with half
    /// the stroke, inside the seal's 32 pt circle, and the rows spanning
    /// most of it, as the seal fills the orb.
    func testTheChecklistFillsTheOrbAsTheSealDoes() {
        let side: CGFloat = 32
        let square = CGRect(x: 0, y: 0, width: side, height: side)
        let halfStroke = side * MuhasbaChecklist.lineWeight / 2
        XCTAssertEqual(MuhasbaChecklist.rowCentres.count, MuhasbaChecklistMotion.marks)
        XCTAssertEqual(MuhasbaChecklist.rowCentres, MuhasbaChecklist.rowCentres.sorted(), "The rows go down the orb")
        XCTAssertGreaterThanOrEqual(side * MuhasbaChecklist.lineWeight, 2, "The strokes read at the orb's size")
        var xs: [CGFloat] = []
        var ys: [CGFloat] = []
        for row in MuhasbaChecklist.rowCentres.indices {
            let check = points(of: MuhasbaChecklist.check(row, in: square))
            let line = points(of: MuhasbaChecklist.line(row, in: square))
            XCTAssertEqual(check.count, 3, "Row \(row + 1): a check mark is two strokes")
            XCTAssertEqual(line.count, 2, "Row \(row + 1): one short line")
            guard check.count == 3, line.count == 2 else { continue }
            XCTAssertGreaterThan(check[1].y, check[0].y, "Row \(row + 1): down to the foot")
            XCTAssertLessThan(check[2].y, check[0].y, "Row \(row + 1): then up past the start")
            XCTAssertEqual(line[0].y, line[1].y, accuracy: 0.001, "Row \(row + 1): the line is level")
            XCTAssertGreaterThan(line[0].x, check.map(\.x).max() ?? 0, "Row \(row + 1): the line follows its check mark")
            for point in check + line {
                let dx = point.x - side / 2
                let dy = point.y - side / 2
                XCTAssertLessThanOrEqual(
                    (dx * dx + dy * dy).squareRoot() + halfStroke, side / 2,
                    "Row \(row + 1) leaves the seal's circle at \(point)"
                )
                xs.append(point.x)
                ys.append(point.y)
            }
        }
        let width = (xs.max() ?? 0) - (xs.min() ?? 0)
        let height = (ys.max() ?? 0) - (ys.min() ?? 0)
        XCTAssertGreaterThanOrEqual(width / side, 0.7, "The checklist fills the orb as the seal does")
        XCTAssertGreaterThanOrEqual(height / side, 0.6, "The checklist fills the orb as the seal does")
    }

    // MARK: - One view

    /// The Chain of Transmission and Self-accountability (Muhasba) are the
    /// one gold entry, each with its own words, glyph, page and identifier;
    /// neither draws a card of its own. Your Daily Personal Zikr keeps its
    /// emerald card and the Silsila's living seal. Read from the app's
    /// sources beside these tests.
    func testTheTwoGoldCardsAreOneView() throws {
        let shared = try appSource("DarulIrfanApp/Features/Zikr/ZikrGoldEntry.swift")
        XCTAssertTrue(shared.contains("struct ZikrGoldEntry<Glyph: View, Destination: View>: View"))
        for look in [
            "0xE0B75F", "0xFFE9A8", "0xB48A2C", ".fill(.ultraThinMaterial)", ".diShimmer()",
            "DIOctagram(innerRatio: 0.5)", "cornerRadius: 22", "HalqahInk.goldText", "DIColor.textPrimary",
            #"Image(systemName: "chevron.forward")"#, ".accessibilityElement(children: .combine)",
        ] {
            XCTAssertTrue(shared.contains(look), "The gold entry has lost \(look)")
        }
        let cards: [(file: String, reads: [String])] = [
            ("DarulIrfanApp/Features/Zikr/ZikrShajraLink.swift", [
                "ZikrGoldEntry(", #"titleKey: "Chain of Transmission""#,
                #"subtitleKey: "Shajra Silsila Naqshbandia Owaisiah""#,
                "DISealEmblem(diameter: 32, glow: false)", "ShajraView()",
            ]),
            ("DarulIrfanApp/Features/Zikr/MuhasbaLink.swift", [
                "ZikrGoldEntry(", #"titleKey: "Self-accountability (Muhasba)""#,
                "MuhasbaChecklistGlyph()", "MyDayView(dependencies: dependencies, appState: appState)",
                #".accessibilityIdentifier("muhasba-entry")"#,
            ]),
        ]
        for card in cards {
            let source = try appSource(card.file)
            for words in card.reads {
                XCTAssertTrue(source.contains(words), "\(card.file) should read \(words)")
            }
            for own in ["NavigationLink", "RoundedRectangle", ".diShimmer()", "DIOctagram", "ZikrEmeraldEntry", "DILivingSealMark"] {
                XCTAssertFalse(source.contains(own), "\(card.file) draws a card of its own: \(own)")
            }
        }
        let personal = try appSource("DarulIrfanApp/Features/MyDay/PersonalZikrView.swift")
        XCTAssertTrue(personal.contains("ZikrEmeraldEntry("), "Your Daily Personal Zikr keeps its emerald card")
        XCTAssertTrue(personal.contains(#"identifier: "personal-zikr-entry""#))
        let emerald = try appSource("DarulIrfanApp/Features/Zikr/ZikrEmeraldEntry.swift")
        XCTAssertTrue(emerald.contains("DILivingSealMark(diameter: 42)"), "The emerald card keeps the living seal")
        XCTAssertFalse(emerald.contains("muhasba-entry"), "Self-accountability left the emerald card")
    }

    // MARK: - Helpers

    /// Each check mark's drawn part and opacity at `time`, top row first.
    private func assertChecks(
        at time: Double, drawn: [Double], opacity: Double, file: StaticString = #filePath, line: UInt = #line
    ) {
        let checks = MuhasbaChecklistMotion.checks(at: time)
        XCTAssertEqual(checks.count, drawn.count, "At \(time) s", file: file, line: line)
        for (row, (check, expected)) in zip(checks, drawn).enumerated() {
            XCTAssertEqual(check.drawn, expected, accuracy: 1e-9, "Check \(row + 1) drawn at \(time) s", file: file, line: line)
            XCTAssertEqual(check.opacity, opacity, accuracy: 1e-9, "Check \(row + 1) opacity at \(time) s", file: file, line: line)
        }
    }

    /// The ends of a path's straight strokes, in order.
    private func points(of path: Path) -> [CGPoint] {
        var found: [CGPoint] = []
        path.forEach { element in
            switch element {
            case .move(to: let point), .line(to: let point):
                found.append(point)
            default:
                break
            }
        }
        return found
    }

    /// An app source file, read from beside these tests.
    private func appSource(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
}
