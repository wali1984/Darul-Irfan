#if DEBUG
import UIKit

/// Sample articles for a test run started with `--uitesting-articles`, so
/// that the list and an article's page can be looked at before the Markaz
/// has published its first. The words say what they are; no build that is
/// released holds them.
enum MarkazArticlesFixture {
    static let argument = "--uitesting-articles"

    /// The sample list, or nil in a run that did not ask for it.
    static func document() -> MarkazArticlesDocument? {
        guard ProcessInfo.processInfo.arguments.contains(argument) else { return nil }
        return MarkazArticlesDocument(revision: 1, articles: [withPicture(), plain()])
    }

    private static func day(_ day: Int, hour: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)) ?? Date()
    }

    private static func withPicture() -> MarkazArticle {
        MarkazArticle(
            id: "ar-00000000000000a1",
            publishedAt: day(6, hour: 10),
            english: MarkazArticleText(
                title: "A sample article",
                byline: "Dar-ul-Irfan, Munara",
                blocks: [
                    MarkazArticleBlock(
                        kind: .paragraph,
                        text: "This is a sample article. It is here so that the page can be looked at before the first article is published."
                    ),
                    MarkazArticleBlock(kind: .heading, text: "What an article can hold"),
                    MarkazArticleBlock(
                        kind: .paragraph,
                        text: "An article has a title and a text, in English, in Urdu, or in both. It may also have a summary line, the writer's name and one picture."
                    ),
                    MarkazArticleBlock(kind: .quote, text: "A quotation is set apart from the text, like this one."),
                    MarkazArticleBlock(kind: .paragraph, text: "Each reader sees the article in the language of the app.")
                ]
            ),
            urdu: MarkazArticleText(
                title: "ایک نمونہ مضمون",
                byline: "دارالعرفان، منارہ",
                blocks: [
                    MarkazArticleBlock(
                        kind: .paragraph,
                        text: "یہ ایک نمونہ مضمون ہے۔ یہ اس لیے رکھا گیا ہے کہ پہلا مضمون شائع ہونے سے پہلے صفحہ دیکھا جا سکے۔"
                    ),
                    MarkazArticleBlock(kind: .heading, text: "مضمون میں کیا ہو سکتا ہے"),
                    MarkazArticleBlock(
                        kind: .paragraph,
                        text: "مضمون کا ایک عنوان اور ایک متن ہوتا ہے، انگریزی میں، اردو میں، یا دونوں میں۔ اس کے ساتھ ایک خلاصہ، لکھنے والے کا نام اور ایک تصویر بھی ہو سکتی ہے۔"
                    ),
                    MarkazArticleBlock(kind: .quote, text: "اقتباس متن سے الگ دکھایا جاتا ہے، جیسے یہ۔"),
                    MarkazArticleBlock(kind: .paragraph, text: "ہر پڑھنے والا مضمون ایپ کی زبان میں دیکھتا ہے۔")
                ]
            ),
            picture: samplePicture()
        )
    }

    private static func plain() -> MarkazArticle {
        MarkazArticle(
            id: "ar-00000000000000a2",
            publishedAt: day(3, hour: 9),
            english: MarkazArticleText(
                title: "A second sample, without a picture",
                excerpt: "A summary line written by the staff stands under the title.",
                blocks: [
                    MarkazArticleBlock(
                        kind: .paragraph,
                        text: "An article without a picture is listed like the other updates."
                    )
                ]
            ),
            urdu: MarkazArticleText(
                title: "دوسرا نمونہ، تصویر کے بغیر",
                excerpt: "عملے کا لکھا ہوا خلاصہ عنوان کے نیچے آتا ہے۔",
                blocks: [
                    MarkazArticleBlock(
                        kind: .paragraph,
                        text: "تصویر کے بغیر مضمون باقی خبروں کی طرح فہرست میں آتا ہے۔"
                    )
                ]
            )
        )
    }

    /// A plain emerald picture with the seal, drawn here and kept as a file
    /// for the run: it holds the place a real picture takes.
    private static func samplePicture() -> MarkazArticlePicture? {
        let size = CGSize(width: 1600, height: 900)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [
                UIColor(red: 0.02, green: 0.29, blue: 0.20, alpha: 1).cgColor,
                UIColor(red: 0.04, green: 0.45, blue: 0.31, alpha: 1).cgColor
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(
                    gradient,
                    start: .zero,
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            }
            if let seal = UIImage(named: "BrandEmblem") {
                let side: CGFloat = 520
                seal.draw(
                    in: CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side),
                    blendMode: .normal,
                    alpha: 0.9
                )
            }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("markaz-article-sample.jpg")
        guard let data = image.jpegData(compressionQuality: 0.85),
              (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return MarkazArticlePicture(url: url, width: Int(size.width), height: Int(size.height))
    }
}
#endif
