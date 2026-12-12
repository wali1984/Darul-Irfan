import XCTest
import SwiftUI
import UIKit
import CoreText
@testable import DarulIrfan

/// The cut on the right side of Urdu text (owner, 10 December 2026). A line
/// that starts with ک draws the head of the letter past the right edge of
/// its text; SwiftUI's own drawing on screen cuts it there, the app's
/// renderer (WholeInkTextRenderer, through `.diWholeInk()`) draws it whole
/// and lays the text out as before. Where a text may shrink to fit, the
/// modifier stands aside, unless the text is marked as words
/// (`evenWhenShrinking`, `wholeInkEvenWhenShrinking`). The call-site tests
/// read the app's sources, so a fix taken off a call site fails too.
final class WholeInkTextTests: XCTestCase {
    /// "Book": the owner saw the cut on book pages, and ک overhangs most.
    private static let word = "کتاب"
    private static let sentence = "کتاب کو گھر کے کمرے میں کس نے رکھا؟ کیا کوئی گیا؟ کہ کام کر کے گھر گیا۔"
    private static let margin = 30
    /// "Tauheed", the title the owner saw cut on the Theme of the day card:
    /// with the dots of its first letter cut it read as another word.
    private static let tauheed = "\u{062A}\u{0648}\u{062D}\u{06CC}\u{062F}"
    /// "Open" in Urdu (the string catalogue's), the label of that card's
    /// pill, which may shrink. Its first letter overhangs most.
    private static let openLabel = "\u{06A9}\u{06BE}\u{0648}\u{0644}\u{06CC}\u{06BA}"

    /// Compared with an uncut picture of the same word (a picture is never
    /// cut), so a renderer that still cut part of the head would fail, not
    /// only one that drew no ink past the edge at all.
    @MainActor
    func testTheFirstLetterOfAnUrduLineIsDrawnWholeOnScreen() throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("Text renderers start with iOS 18") }
        let name = try Self.nastaliq()
        let word = Text(verbatim: Self.word).font(.custom(name, fixedSize: 40)).fixedSize()
        let cut = try Self.screenImage(of: word)
        let whole = try Self.screenImage(of: word.diWholeInk())
        let reference = try Self.picture(of: word)
        XCTAssertGreaterThan(Self.inkPixels(in: cut, columns: 0..<cut.width), 0, "The word is on screen")
        let tip = try XCTUnwrap(Self.lastInkColumn(in: reference), "The picture has ink")
        XCTAssertGreaterThan(tip, reference.width - Self.margin + 4,
                             "The head of the first letter reaches past the text's frame")
        let cutTip = try XCTUnwrap(Self.lastInkColumn(in: cut))
        XCTAssertLessThan(cutTip, tip - 4,
                          "SwiftUI's own drawing on screen cuts the head (if not, a later iOS stopped cutting and the renderer may not be needed)")
        let wholeTip = try XCTUnwrap(Self.lastInkColumn(in: whole))
        XCTAssertLessThanOrEqual(abs(wholeTip - tip), 2,
                                 "The renderer draws the head as far right as an uncut picture")
    }

    /// A text that may shrink, its factor set outside the modifier: by
    /// default `.diWholeInk()` sees the factor and leaves the text to
    /// SwiftUI's own drawing, because under a renderer a sign drawn alone
    /// from a font that lacks it keeps its full size (measured on the
    /// simulator's screen, 10 December 2026: the salawat sign by itself, in
    /// the system font and in both Nastaliq faces). A capture of a window
    /// inside a test does not show that difference (measured the same day:
    /// the sign, shrunk, was drawn the same with and without the renderer),
    /// but it does show a word's first letter cut or whole, so an Urdu word
    /// stands in for the sign here. Marked as words, the text gets the
    /// renderer. (The Shajra's node no longer draws the sign alone in the
    /// system font: see testTheProphetsSignFitsItsStarOnEveryRoute.)
    @MainActor
    func testATextThatMayShrinkIsLeftToSwiftUIsDrawingUnlessMarkedAsWords() throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("Text renderers start with iOS 18") }
        let name = try Self.nastaliq()
        let word = Text(verbatim: Self.word).font(.custom(name, fixedSize: 40))
        let full = try Self.picture(of: word.fixedSize())
        let fullBox = try XCTUnwrap(Self.inkBox(in: full), "The word is drawn")
        let squeeze = (CGFloat(full.width - 2 * Self.margin) * 0.7).rounded()
        func squeezed<V: View>(_ text: V) -> some View {
            text
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(width: squeeze)
        }
        let shrunk = try XCTUnwrap(Self.inkBox(in: Self.picture(of: squeezed(word))), "The shrunk word is drawn")
        XCTAssertLessThan(Double(shrunk.height), Double(fullBox.height) * 0.85, "The frame makes the word shrink")
        let plain = try Self.screenImage(of: squeezed(word))
        let aside = try Self.screenImage(of: squeezed(word.diWholeInk()))
        let marked = try Self.screenImage(of: squeezed(word.diWholeInk(evenWhenShrinking: true)))
        let control = try Self.screenImage(of: squeezed(word.textRenderer(WholeInkTextRenderer())))
        let plainTip = try XCTUnwrap(Self.lastInkColumn(in: plain), "The word is on screen")
        let controlTip = try XCTUnwrap(Self.lastInkColumn(in: control), "The word is on screen under the renderer")
        XCTAssertGreaterThan(controlTip, plainTip + 3,
                             "The capture tells the two drawings apart: under the renderer the head of the first letter is not cut")
        XCTAssertTrue(Self.drawnAlike(aside, plain),
                      "By default the modifier sees the factor and leaves the text to SwiftUI's drawing")
        XCTAssertTrue(Self.drawnAlike(marked, control),
                      "Marked as words, the text gets the renderer though it may shrink")
    }

    /// The renderer draws every line where SwiftUI laid it out. Pictures are
    /// never cut, so with and without the renderer a picture of the same
    /// text must be the same size with its ink in the same rows and columns:
    /// a line moved by a few points, or mirrored, fails. The screen captures
    /// show that the renderer did draw this text.
    @MainActor
    func testTheRendererMovesNoLine() throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("Text renderers start with iOS 18") }
        let name = try Self.nastaliq()
        let text = Text(verbatim: Self.sentence)
            .font(.custom(name, fixedSize: 17))
            .lineSpacing(10)
            .frame(width: 280, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.layoutDirection, .rightToLeft)
        let plain = try Self.picture(of: text)
        let drawn = try Self.picture(of: text.diWholeInk())
        XCTAssertGreaterThan(plain.height - 2 * Self.margin, 60, "The sentence wraps onto more than one line")
        XCTAssertEqual(drawn.width, plain.width)
        XCTAssertEqual(drawn.height, plain.height)
        let plainBox = try XCTUnwrap(Self.inkBox(in: plain), "The sentence is drawn")
        let drawnBox = try XCTUnwrap(Self.inkBox(in: drawn), "The sentence is drawn under the renderer")
        XCTAssertLessThanOrEqual(abs(drawnBox.minX - plainBox.minX), 1, "The ink starts in the same column")
        XCTAssertLessThanOrEqual(abs(drawnBox.maxX - plainBox.maxX), 1, "The ink ends in the same column")
        XCTAssertLessThanOrEqual(abs(drawnBox.minY - plainBox.minY), 1, "The ink starts on the same row")
        XCTAssertLessThanOrEqual(abs(drawnBox.maxY - plainBox.maxY), 1, "The ink ends on the same row")
        XCTAssertTrue(Self.agree(Self.inkCounts(in: drawn, perRow: true), Self.inkCounts(in: plain, perRow: true)),
                      "Each row holds the same ink")
        XCTAssertTrue(Self.agree(Self.inkCounts(in: drawn, perRow: false), Self.inkCounts(in: plain, perRow: false)),
                      "Each column holds the same ink")
        let cut = try Self.screenImage(of: text)
        let whole = try Self.screenImage(of: text.diWholeInk())
        let right = (cut.width - Self.margin)..<cut.width
        XCTAssertGreaterThan(Self.inkPixels(in: whole, columns: right), Self.inkPixels(in: cut, columns: right),
                             "On screen the renderer drew this text: the first letters past the frame are not cut")
    }

    /// A shared picture (ImageRenderer) never cut the ink, so the share
    /// cards need no renderer. If this fails, a later iOS cuts pictures too:
    /// put `.diWholeInk()` on the content of ShareCard and MyDayReportViews.
    @MainActor
    func testAPictureDrawsTheFirstLetterWholeWithoutTheRenderer() throws {
        let name = try Self.nastaliq()
        let content = Text(verbatim: Self.word)
            .font(.custom(name, fixedSize: 40))
            .foregroundStyle(.black)
            .fixedSize()
            .padding(CGFloat(Self.margin))
        let renderer = ImageRenderer(content: content)
        renderer.scale = 1
        renderer.isOpaque = false
        let image = try XCTUnwrap(renderer.cgImage)
        XCTAssertGreaterThan(Self.inkPixels(in: image, columns: (image.width - Self.margin)..<image.width), 0)
    }

    /// The owner's report (10 December 2026): in Urdu the Theme of the day
    /// title "Tauheed" lost a dot of its first letter at the right edge and
    /// read as another word. The Urdu interface sets that title with
    /// `diInterfaceFont`, which must draw it as `.diWholeInk()` does, the
    /// dots whole. Drawn at the phone's scale, so the dots are more than a
    /// few pixels, with a defaults store of its own in which Nastaliq is
    /// chosen, whatever the simulator saved. Since 11 December 2026 the
    /// interface face is Jameel Noori Nastaleeq (`AppFonts.interfaceUrduName`,
    /// set 1.4 times larger); where its letters reach past the frame, they
    /// are drawn, not cut.
    @MainActor
    func testTheUrduInterfaceFontDrawsTheDotsOfTauheedWhole() throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("Text renderers start with iOS 18") }
        let name = try XCTUnwrap(AppFonts.interfaceUrduName, "The interface has an Urdu face")
        let suite = "WholeInkTextTests.\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        store.set(true, forKey: AppFonts.nastaliqPreferenceKey)
        let scale: CGFloat = 3
        let title = Text(verbatim: Self.tauheed)
        let font = Font.custom(name, fixedSize: AppFonts.interfaceUrduSize(40)).weight(.heavy)
        let viaInterface = try Self.screenImage(
            of: Self.inUrdu(title.diInterfaceFont(.title2, weight: .heavy, scaledSize: 40).fixedSize(), store: store),
            scale: scale)
        let byHand = try Self.screenImage(
            of: Self.inUrdu(title.font(font).diWholeInk().fixedSize(), store: store), scale: scale)
        let cut = try Self.screenImage(of: Self.inUrdu(title.font(font).fixedSize(), store: store), scale: scale)
        let reference = try Self.picture(of: Self.inUrdu(title.font(font).fixedSize(), store: store), scale: scale)
        let margin = Self.margin * Int(scale)
        XCTAssertEqual(viaInterface.width, cut.width, "The title is set in the interface face, at its size")
        XCTAssertEqual(viaInterface.height, cut.height, "The title is set in the interface face, at its size")
        XCTAssertTrue(Self.drawnAlike(viaInterface, byHand),
                      "Urdu interface text is drawn as .diWholeInk() draws it")
        let tip = try XCTUnwrap(Self.lastInkColumn(in: reference), "The picture has ink")
        if tip > reference.width - margin + 1 {
            XCTAssertFalse(Self.drawnAlike(byHand, cut), "The comparison tells dots drawn whole from dots cut")
            let right = (cut.width - margin)..<cut.width
            XCTAssertGreaterThan(Self.inkPixels(in: viaInterface, columns: right), Self.inkPixels(in: cut, columns: right),
                                 "The dots past the frame are drawn, not cut")
        }
    }

    /// Jameel Noori Nastaleeq is the Urdu interface face, registered from
    /// the bundle, and its letters join and form its ligatures: "Tauheed",
    /// five letters, shapes into fewer glyphs than letters (two, as the
    /// font draws it).
    @MainActor
    func testJameelNooriIsTheInterfaceFaceAndItsLettersJoin() throws {
        let name = try XCTUnwrap(AppFonts.jameelNooriName, "JameelNooriNastaleeq.ttf is bundled and registered")
        XCTAssertEqual(AppFonts.interfaceUrduName, name)
        XCTAssertEqual(AppFonts.interfaceUrduSize(10), 14, accuracy: 0.001)
        XCTAssertEqual(AppFonts.urduNastaliqName, name, "Book and reading text are in the same face (owner, 11 December 2026)")
        let font = try XCTUnwrap(UIFont(name: name, size: 30))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: Self.tauheed, attributes: [.font: font]))
        let glyphs = CTLineGetGlyphCount(line)
        XCTAssertGreaterThan(glyphs, 0)
        XCTAssertLessThan(glyphs, Self.tauheed.unicodeScalars.count, "The letters join into ligatures")
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let runFont = attributes[kCTFontAttributeName as String] as! CTFont
            XCTAssertEqual(CTFontCopyFamilyName(runFont) as String, "Jameel Noori Nastaleeq", "No fallback face")
        }
    }

    /// A label of words that may shrink, marked as words
    /// (`wholeInkEvenWhenShrinking`, as the Theme of the day card's Open pill
    /// is): it gets the renderer, so the head of its first letter is drawn
    /// as far as in an uncut picture of the shrunk label, and it still
    /// shrinks to fit. Unmarked, the modifier stands aside and SwiftUI cuts
    /// the head. The label's width is a whole number of points, so the
    /// picture's columns are the screen's.
    @MainActor
    func testAWordLabelThatMayShrinkIsDrawnWholeAndStillShrinks() throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("Text renderers start with iOS 18") }
        // Measured in Apple's Nastaliq, whose first letter reaches past
        // its frame: the mechanism, whatever face the interface uses.
        let face = try Self.nastaliq()
        let suite = "WholeInkTextTests.\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        store.set(true, forKey: AppFonts.nastaliqPreferenceKey)
        let word = Text(verbatim: Self.openLabel)
        let full = try Self.picture(of: Self.inUrdu(word
            .diInterfaceFont(.subheadline, weight: .bold, scaledSize: 40)
            .fixedSize().environment(\.diInterfaceUrduFace, face), store: store))
        let fullBox = try XCTUnwrap(Self.inkBox(in: full), "The word is drawn")
        let squeeze = (CGFloat(full.width - 2 * Self.margin) * 0.7).rounded()
        func label(markedAsWords: Bool) throws -> some View {
            try Self.inUrdu(word
                .diInterfaceFont(.subheadline, weight: .bold, scaledSize: 40,
                                 wholeInkEvenWhenShrinking: markedAsWords)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(width: squeeze)
                .environment(\.diInterfaceUrduFace, face), store: store)
        }
        let shrunkPicture = try Self.picture(of: label(markedAsWords: false))
        let shrunk = try XCTUnwrap(Self.inkBox(in: shrunkPicture), "The shrunk word is drawn")
        XCTAssertLessThan(Double(shrunk.height), Double(fullBox.height) * 0.85, "The frame makes the word shrink")
        let asideImage = try Self.screenImage(of: label(markedAsWords: false))
        let wholeImage = try Self.screenImage(of: label(markedAsWords: true))
        let aside = try XCTUnwrap(Self.inkBox(in: asideImage), "The unmarked label is on screen")
        let whole = try XCTUnwrap(Self.inkBox(in: wholeImage), "The marked label is on screen")
        XCTAssertLessThan(aside.maxX, shrunk.maxX - 3,
                          "Unmarked, SwiftUI's own drawing cuts the head of the first letter: the cut the mark is for")
        XCTAssertLessThanOrEqual(abs(whole.maxX - shrunk.maxX), 2,
                                 "Marked as words, it gets the renderer: the head is drawn as far as in an uncut picture")
        XCTAssertLessThanOrEqual(abs(whole.height - shrunk.height), 3, "It still shrinks")
        XCTAssertLessThanOrEqual(abs(whole.width - shrunk.width), 3, "It still shrinks, and is drawn whole")
    }

    /// The salawat sign in the Shajra's first node (ShajraProphetSign): set
    /// in Amiri Quran, which has the sign, at a size that fits the 36 pt star
    /// (ShajraRow.nodeSide) without shrinking. So it is drawn the same, at
    /// its full size and inside the star, whether or not a whole-ink
    /// renderer reaches it from the page above (the Method of Zikr and the
    /// meeting room put one on their whole page in Urdu, and the Shajra
    /// opens from them).
    @MainActor
    func testTheProphetsSignFitsItsStarOnEveryRoute() throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("Text renderers start with iOS 18") }
        let face = try XCTUnwrap(UIFont(name: AppFonts.generalArabicName, size: 24),
                                 "Amiri Quran is bundled and registered")
        var sign: UniChar = 0xFDFA
        var glyph: CGGlyph = 0
        let hasSign = CTFontGetGlyphsForCharacters(CTFontCreateWithName(face.fontName as CFString, 24, nil),
                                                   &sign, &glyph, 1)
        XCTAssertTrue(hasSign, "Amiri Quran has the salawat sign, so no other font draws it")
        let side = 36
        let star = Self.margin..<(Self.margin + side)
        let unframedImage = try Self.screenImage(of: ShajraProphetSign().fixedSize())
        let unframed = try XCTUnwrap(Self.inkBox(in: unframedImage), "The sign is drawn at its own size")
        let framed = try Self.screenImage(of: ShajraProphetSign()
            .frame(width: CGFloat(side), height: CGFloat(side)))
        let inherited = try Self.screenImage(of: ShajraProphetSign()
            .frame(width: CGFloat(side), height: CGFloat(side))
            .textRenderer(WholeInkTextRenderer()))
        for (route, image) in [("by SwiftUI", framed), ("under a renderer from above", inherited)] {
            let box = try XCTUnwrap(Self.inkBox(in: image), "The sign is drawn \(route)")
            XCTAssertLessThanOrEqual(abs(box.width - unframed.width), 2, "Full size, not shrunk, \(route)")
            XCTAssertLessThanOrEqual(abs(box.height - unframed.height), 2, "Full size, not shrunk, \(route)")
            XCTAssertTrue(star.contains(box.minX) && star.contains(box.maxX), "Inside the star, \(route)")
            XCTAssertTrue(star.contains(box.minY) && star.contains(box.maxY), "Inside the star, \(route)")
        }
    }

    /// What marks a text as words where its letters are not known in
    /// advance (a name the person typed, a search topic with or without its
    /// Urdu): letters of the Arabic script. Its signs and digits alone are
    /// not words, and neither are Latin letters.
    func testArabicLettersAreWordsAndSignsOrDigitsAloneAreNot() {
        XCTAssertTrue(ScriptDirection.hasArabicLetters(Self.tauheed))
        XCTAssertTrue(ScriptDirection.hasArabicLetters("Zikr " + Self.openLabel), "Urdu with Latin")
        XCTAssertFalse(ScriptDirection.hasArabicLetters("Salah"), "Latin letters alone")
        XCTAssertFalse(ScriptDirection.hasArabicLetters("\u{FDFA}"), "The salawat sign alone")
        XCTAssertFalse(ScriptDirection.hasArabicLetters("\u{06F1}\u{06F2}:\u{06F3}\u{06F0}"), "Urdu digits alone")
        XCTAssertFalse(ScriptDirection.hasArabicLetters("12:30\u{06D4}"), "Digits and the Urdu full stop")
        XCTAssertFalse(ScriptDirection.hasArabicLetters(""))
    }

    // MARK: - Call sites

    /// Every text in the app that may shrink, its `minimumScaleFactor` in the
    /// same chain after its Urdu font (`diInterfaceFont`) or `.diWholeInk`,
    /// is marked as words, or is one of the few left to SwiftUI's drawing on
    /// purpose. Unmarked, the modifier stands aside and the first letter is
    /// cut (testAWordLabelThatMayShrinkIsDrawnWholeAndStillShrinks). Read
    /// from the app's sources beside these tests, so a mark taken off a call
    /// site (the Theme of the day card's Open pill, say) fails here.
    func testEveryTextThatMayShrinkIsMarkedAsWordsOrListed() throws {
        // Left to SwiftUI's drawing on purpose, by file: none is Urdu words.
        let leftAside = [
            // A prayer's time alone, under its bead.
            "MyDayPrayerViews.swift": 1,
            // A surah's name in Latin letters, shown in English only.
            "QuranTabView.swift": 1,
            // The last-prayer pill as a whole: its words carry marks of their
            // own, its time and its dot do not.
            "TodayHeroView.swift": 1,
        ]
        let app = Self.sourceRoot.appendingPathComponent("DarulIrfanApp")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil),
                                  "The app's sources are beside these tests")
        var marked = 0
        var unmarked: [String: Int] = [:]
        for case let url as URL in files where url.pathExtension == "swift" {
            let lines = try String(contentsOf: url, encoding: .utf8)
                .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                .map(String.init)
            for (index, line) in lines.enumerated() {
                guard line.contains(".diInterfaceFont(") || line.contains(".diWholeInk(") else { continue }
                // The call, over as many lines as its parentheses run.
                var call = line
                var end = index
                while call.filter({ $0 == "(" }).count > call.filter({ $0 == ")" }).count, end + 1 < lines.count {
                    end += 1
                    call += lines[end]
                }
                // The modifiers after it in the same chain, up to six lines.
                var shrinks = false
                for next in lines[(end + 1)..<min(end + 7, lines.count)] {
                    let trimmed = next.trimmingCharacters(in: .whitespaces)
                    if trimmed.contains(".minimumScaleFactor(") {
                        shrinks = true
                        break
                    }
                    if !trimmed.isEmpty, !trimmed.hasPrefix("."), !trimmed.hasPrefix("//") { break }
                }
                guard shrinks else { continue }
                if call.contains("wholeInkEvenWhenShrinking:") || call.contains("evenWhenShrinking:") {
                    marked += 1
                } else {
                    unmarked[url.lastPathComponent, default: 0] += 1
                }
            }
        }
        XCTAssertGreaterThan(marked, 0, "The scan finds the texts marked as words")
        XCTAssertEqual(unmarked, leftAside,
                       "A text that may shrink after its Urdu font is marked as words, or listed here with the reason")
    }

    /// Two call sites keep the choice made for them. A book page puts the
    /// renderer on its right-to-left blocks only, not on the whole page, so
    /// English text and its dotted link underlines are drawn as SwiftUI
    /// draws them. The Shajra's first node draws the salawat sign through
    /// ShajraProphetSign, which fits its star under any renderer
    /// (testTheProphetsSignFitsItsStarOnEveryRoute). Read from the app's
    /// sources beside these tests.
    func testTheBookPageAndTheShajraNodeKeepTheirWholeInkChoices() throws {
        let page = try Self.appSource("DarulIrfanApp/Features/Library/BookTextReaderView.swift")
        let start = try XCTUnwrap(page.range(of: "struct FormattedBookPage: View {"), "The book page is there")
        let body = try XCTUnwrap(page.range(of: "var body: some View {", range: start.upperBound..<page.endIndex),
                                 "The book page has its body")
        let next = try XCTUnwrap(page.range(of: "private var pageIsRightToLeft", range: body.upperBound..<page.endIndex),
                                 "The page's direction follows its body")
        XCTAssertFalse(page[body.upperBound..<next.lowerBound].contains(".diWholeInk("),
                       "No renderer on the whole page: a left-to-right block is drawn as SwiftUI draws it")
        XCTAssertTrue(page.contains(".wholeInkIfRightToLeft(rightToLeft)"),
                      "A right-to-left block of a page takes the renderer")
        let shajra = try Self.appSource("DarulIrfanApp/Features/More/ShajraView.swift")
        let badge = try XCTUnwrap(shajra.range(of: "private struct ShajraNodeBadge: View {"), "The node's badge is there")
        let sign = try XCTUnwrap(shajra.range(of: "struct ShajraProphetSign: View {", range: badge.upperBound..<shajra.endIndex),
                                 "The sign's own view follows the badge")
        XCTAssertTrue(shajra[badge.upperBound..<sign.lowerBound].contains("ShajraProphetSign()"),
                      "The Holy Prophet's node draws the sign through ShajraProphetSign")
    }

    // MARK: - Helpers

    /// The folder that holds the app's sources and these tests.
    private static var sourceRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// An app source file, read from beside these tests.
    private static func appSource(_ path: String) throws -> String {
        try String(contentsOf: sourceRoot.appendingPathComponent(path), encoding: .utf8)
    }

    private static func nastaliq() throws -> String {
        guard let name = AppFonts.appleNastaliqName else { throw XCTSkip("No Nastaliq face on this device") }
        return name
    }

    /// `view` in black on white with a clear margin, drawn by the screen's own
    /// path (a window in the app's scene), where SwiftUI cuts text ink. The
    /// window is a whole number of points and the picture is painted white
    /// first, so no unpainted pixel reads as ink; a window that was not
    /// drawn fails the test. `scale` is pixels per point.
    @MainActor
    private static func screenImage<V: View>(of view: V, scale: CGFloat = 1) throws -> CGImage {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            throw XCTSkip("No window scene to draw on")
        }
        let host = UIHostingController(rootView: view
            .foregroundStyle(.black)
            .padding(CGFloat(margin))
            .background(Color.white))
        host.safeAreaRegions = []
        host.view.backgroundColor = .white
        let fit = host.sizeThatFits(in: CGSize(width: 2_000, height: 2_000))
        let size = CGSize(width: fit.width.rounded(.up), height: fit.height.rounded(.up))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        var drawn = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            drawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return try XCTUnwrap(drawn ? image.cgImage : nil, "The window was drawn")
    }

    /// `view` in black on white with the same margin, as a picture
    /// (ImageRenderer), which never cuts text ink: the uncut reference.
    @MainActor
    private static func picture<V: View>(of view: V, scale: CGFloat = 1) throws -> CGImage {
        let renderer = ImageRenderer(content: view
            .foregroundStyle(.black)
            .padding(CGFloat(margin))
            .background(Color.white))
        renderer.scale = scale
        return try XCTUnwrap(renderer.cgImage, "The picture was drawn")
    }

    /// `view` as the Urdu interface shows it: the root's Urdu locale, right
    /// to left, and `store` for the settings it reads.
    @MainActor
    private static func inUrdu<V: View>(_ view: V, store: UserDefaults) throws -> some View {
        let urdu = Locale(identifier: try XCTUnwrap(AppLanguage.urdu.forcedLocaleIdentifier))
        return view
            .environment(\.locale, urdu)
            .environment(\.layoutDirection, .rightToLeft)
            .defaultAppStorage(store)
    }

    /// Two screen captures show the same drawing: the same size, and no
    /// colour value apart by more than `tolerance` of 255. Captured one
    /// after another in the full suite, one drawing came out with 9 values
    /// of its 645,516 a step apart (11 December 2026), compositing's rounding;
    /// dots cut short differ in thousands of values, by up to 246.
    static func drawnAlike(_ first: CGImage, _ second: CGImage, tolerance: Int = 2) -> Bool {
        guard first.width == second.width, first.height == second.height else { return false }
        let a = pixels(of: first), b = pixels(of: second)
        return zip(a, b).allSatisfy { abs(Int($0) - Int($1)) <= tolerance }
    }

    private static func pixels(of image: CGImage) -> [UInt8] {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return pixels
    }

    /// Whether the pixel at `column`, `row` is ink: opaque enough and dark.
    private static func isInk(_ pixels: [UInt8], width: Int, column: Int, row: Int) -> Bool {
        let index = (row * width + column) * 4
        let alpha = Int(pixels[index + 3])
        let light = (Int(pixels[index]) + Int(pixels[index + 1]) + Int(pixels[index + 2])) / 3
        return alpha > 64 && light < alpha / 2
    }

    /// Ink pixels in the given columns.
    private static func inkPixels(in image: CGImage, columns: Range<Int>) -> Int {
        let width = image.width
        let pixels = pixels(of: image)
        var count = 0
        for row in 0..<image.height {
            for column in columns.clamped(to: 0..<width) where isInk(pixels, width: width, column: column, row: row) {
                count += 1
            }
        }
        return count
    }

    /// The smallest rectangle of pixels that holds all the ink.
    private struct InkBox {
        var minX: Int
        var maxX: Int
        var minY: Int
        var maxY: Int
        var width: Int { maxX - minX + 1 }
        var height: Int { maxY - minY + 1 }
    }

    /// Where the ink is, or nil when there is none.
    private static func inkBox(in image: CGImage) -> InkBox? {
        let width = image.width
        let pixels = pixels(of: image)
        var box: InkBox?
        for row in 0..<image.height {
            for column in 0..<width where isInk(pixels, width: width, column: column, row: row) {
                if var found = box {
                    found.minX = min(found.minX, column)
                    found.maxX = max(found.maxX, column)
                    found.minY = min(found.minY, row)
                    found.maxY = max(found.maxY, row)
                    box = found
                } else {
                    box = InkBox(minX: column, maxX: column, minY: row, maxY: row)
                }
            }
        }
        return box
    }

    /// The rightmost column with ink.
    private static func lastInkColumn(in image: CGImage) -> Int? {
        inkBox(in: image)?.maxX
    }

    /// The number of ink pixels in each row, or in each column.
    private static func inkCounts(in image: CGImage, perRow: Bool) -> [Int] {
        let width = image.width
        let pixels = pixels(of: image)
        var counts = [Int](repeating: 0, count: perRow ? image.height : width)
        for row in 0..<image.height {
            for column in 0..<width where isInk(pixels, width: width, column: column, row: row) {
                counts[perRow ? row : column] += 1
            }
        }
        return counts
    }

    /// True when two lists of ink counts agree, each count within 2 pixels or
    /// a twentieth of the larger one.
    private static func agree(_ first: [Int], _ second: [Int]) -> Bool {
        first.count == second.count && zip(first, second).allSatisfy { pair in
            abs(pair.0 - pair.1) <= max(2, max(pair.0, pair.1) / 20)
        }
    }
}
