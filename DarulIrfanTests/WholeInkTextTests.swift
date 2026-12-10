import XCTest
import SwiftUI
import UIKit
@testable import DarulIrfan

/// The cut on the right side of Urdu text (owner, 10 December 2026). A line
/// that starts with ک draws the head of the letter past the right edge of
/// its text; SwiftUI's own drawing on screen cuts it there, the app's
/// renderer (WholeInkTextRenderer, through `.diWholeInk()`) draws it whole
/// and lays the text out as before. Where a text may shrink to fit, the
/// modifier stands aside.
final class WholeInkTextTests: XCTestCase {
    /// "Book": the owner saw the cut on book pages, and ک overhangs most.
    private static let word = "کتاب"
    private static let sentence = "کتاب کو گھر کے کمرے میں کس نے رکھا؟ کیا کوئی گیا؟ کہ کام کر کے گھر گیا۔"
    private static let margin = 30

    @MainActor
    func testTheFirstLetterOfAnUrduLineIsDrawnWholeOnScreen() throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("Text renderers start with iOS 18") }
        let name = try Self.nastaliq()
        let word = Text(verbatim: Self.word).font(.custom(name, fixedSize: 40)).fixedSize()
        let cut = try Self.screenImage(of: word)
        let whole = try Self.screenImage(of: word.diWholeInk())
        XCTAssertGreaterThan(Self.inkPixels(in: cut, columns: 0..<cut.width), 0, "The word is on screen")
        let right = (cut.width - Self.margin)..<cut.width
        XCTAssertGreaterThan(Self.inkPixels(in: whole, columns: right), Self.inkPixels(in: cut, columns: right),
                             "The head of the ک past the text's right edge is drawn, not cut")
    }

    /// The salawat sign alone, in the system font, shrunk to fit a narrow
    /// badge (the Shajra node): under a renderer it would keep its full size,
    /// so the modifier must leave it to SwiftUI's own drawing.
    @MainActor
    func testAShrinkingTextIsLeftToSwiftUIsDrawing() throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("Text renderers start with iOS 18") }
        func badge(whole: Bool) -> some View {
            Group {
                if whole {
                    Text(verbatim: "\u{FDFA}").font(.system(size: 17, weight: .semibold)).diWholeInk()
                } else {
                    Text(verbatim: "\u{FDFA}").font(.system(size: 17, weight: .semibold))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .frame(width: 26, height: 36)
        }
        let plain = try Self.screenImage(of: badge(whole: false))
        let aside = try Self.screenImage(of: badge(whole: true))
        XCTAssertGreaterThan(Self.inkPixels(in: plain, columns: 0..<plain.width), 0, "The sign is on screen")
        XCTAssertEqual(Self.pixels(of: aside), Self.pixels(of: plain), "The shrinking sign is drawn as before")
    }

    @MainActor
    func testTheRendererMovesNoLine() throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("Text renderers start with iOS 18") }
        let name = try Self.nastaliq()
        func size(whole: Bool) -> CGSize? {
            let text = Text(verbatim: Self.sentence)
                .font(.custom(name, fixedSize: 17))
                .lineSpacing(10)
                .frame(width: 280, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.layoutDirection, .rightToLeft)
            let renderer = whole ? ImageRenderer(content: AnyView(text.diWholeInk())) : ImageRenderer(content: AnyView(text))
            renderer.scale = 1
            return renderer.cgImage.map { CGSize(width: $0.width, height: $0.height) }
        }
        let plain = try XCTUnwrap(size(whole: false))
        XCTAssertGreaterThan(plain.height, 60, "The sentence wraps onto more than one line")
        XCTAssertEqual(size(whole: true), plain)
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

    // MARK: - Helpers

    private static func nastaliq() throws -> String {
        guard let name = AppFonts.appleNastaliqName else { throw XCTSkip("No Nastaliq face on this device") }
        return name
    }

    /// `view` in black on white with a clear margin, drawn by the screen's own
    /// path (a window in the app's scene), where SwiftUI cuts text ink.
    @MainActor
    private static func screenImage<V: View>(of view: V) throws -> CGImage {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            throw XCTSkip("No window scene to draw on")
        }
        let host = UIHostingController(rootView: view
            .foregroundStyle(.black)
            .padding(CGFloat(margin))
            .background(Color.white))
        host.safeAreaRegions = []
        let size = host.sizeThatFits(in: CGSize(width: 2_000, height: 2_000))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return try XCTUnwrap(image.cgImage)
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

    /// Ink pixels (opaque and dark) in the given columns.
    private static func inkPixels(in image: CGImage, columns: Range<Int>) -> Int {
        let width = image.width
        let pixels = pixels(of: image)
        var count = 0
        for row in 0..<image.height {
            for column in columns.clamped(to: 0..<width) {
                let index = (row * width + column) * 4
                let alpha = Int(pixels[index + 3])
                let light = (Int(pixels[index]) + Int(pixels[index + 1]) + Int(pixels[index + 2])) / 3
                if alpha > 64 && light < alpha / 2 {
                    count += 1
                }
            }
        }
        return count
    }
}
