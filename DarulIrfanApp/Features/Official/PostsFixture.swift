#if DEBUG
import Foundation

/// Sample posts for a test run started with `--uitesting-posts`, so that
/// Updates > Posts can be looked at before the Sheikh's Facebook and X
/// accounts are connected. The words say what they are; no build that is
/// released holds them.
enum PostsFixture {
    static let argument = "--uitesting-posts"

    static let facebookID = "facebook:sample-1"
    static let xID = "x:sample-2"

    /// The sample posts, newest first, or nil in a run that did not ask
    /// for them. Made once: the picture is drawn and kept as a file.
    static let listed: [OfficialFeedItem]? = make(now: Date())

    private static func make(now: Date) -> [OfficialFeedItem]? {
        guard ProcessInfo.processInfo.arguments.contains(argument),
              let facebook = URL(string: "https://www.facebook.com/"),
              let x = URL(string: "https://x.com/") else { return nil }
        let opening = "This is a sample post from Facebook."
        let rest = [
            "It is here so that the list can be looked at before the account is connected.",
            "A post is shown with its words, its day and its picture."
        ]
        return [
            OfficialFeedItem(
                id: facebookID,
                source: .facebook,
                kind: .post,
                title: opening,
                body: ([opening] + rest).joined(separator: " "),
                sourceURL: facebook,
                imageURL: MarkazArticlesFixture.samplePicture()?.url,
                videoID: nil,
                publishedAt: now.addingTimeInterval(-2 * 60 * 60),
                isFeatured: false
            ),
            OfficialFeedItem(
                id: xID,
                source: .x,
                kind: .post,
                title: "یہ ایکس کی ایک نمونہ پوسٹ ہے۔",
                body: "یہ ایکس کی ایک نمونہ پوسٹ ہے۔ ایکس کی پوسٹس فیس بک کی پوسٹس کے ساتھ ایک ہی فہرست میں آتی ہیں، نئی سب سے اوپر۔",
                sourceURL: x,
                imageURL: nil,
                videoID: nil,
                publishedAt: now.addingTimeInterval(-26 * 60 * 60),
                isFeatured: false
            )
        ]
    }
}
#endif
