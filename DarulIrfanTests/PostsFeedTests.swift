import Foundation
import XCTest
@testable import DarulIrfan

/// Updates › Posts (pw/POSTS_FEED_CONTRACT.md): the Sheikh's posts on
/// Facebook and on X in one list. A feed page is read item by item, the
/// build names the later sources it reads, and words posted on both accounts
/// are listed once.
final class PostsFeedTests: XCTestCase {

    // MARK: - Reading a page

    /// One item the build cannot read no longer loses the page.
    func testAPageIsReadItemByItem() throws {
        let json = """
        {"items":[
          {"id":"youtube:a","source":"youtube","kind":"video","title":"Bayan","sourceURL":"https://www.youtube.com/watch?v=a","videoID":"a","publishedAt":"2026-12-07T10:00:00Z","isFeatured":false},
          {"id":"telegram:1","source":"telegram","kind":"post","title":"A later source","sourceURL":"https://example.org/1","publishedAt":"2026-12-06T10:00:00Z","isFeatured":false},
          {"id":"x:2","source":"x","kind":"poll","title":"A later kind","sourceURL":"https://example.org/2","publishedAt":"2026-12-05T10:00:00Z","isFeatured":false},
          {"id":"facebook:3","source":"facebook","kind":"post","title":"No date it can read","sourceURL":"https://example.org/3","publishedAt":"last Friday","isFeatured":false},
          {"id":"facebook:4","source":"facebook","kind":"post","title":"No address","publishedAt":"2026-12-04T10:00:00Z","isFeatured":false},
          {"id":"x:1999","source":"x","kind":"post","title":"Remember Allah much.","body":"Remember Allah much.","sourceURL":"https://x.com/oursheikh/status/1999","imageURL":"https://pbs.twimg.com/media/one.jpg","publishedAt":"2026-12-03T10:00:00Z","isFeatured":false},
          "not an item",
          {"id":"facebook:5","source":"facebook","kind":"post","title":"Jumma Mubarak","body":"Jumma Mubarak","sourceURL":"https://www.facebook.com/oursheikh.official/posts/5","publishedAt":"2026-12-02T10:00:00Z","isFeatured":true}
        ],"nextCursor":"0|2026-12-02T10:00:00Z|facebook:5"}
        """
        let page = try JSONDecoder.darulIrfanServer().decode(OfficialFeedPage.self, from: Data(json.utf8))
        XCTAssertEqual(page.items.map(\.id), ["youtube:a", "x:1999", "facebook:5"])
        XCTAssertEqual(page.nextCursor, "0|2026-12-02T10:00:00Z|facebook:5")
        XCTAssertFalse(page.isFromCache)

        let post = try XCTUnwrap(page.items.first { $0.id == "x:1999" })
        XCTAssertEqual(post.source, .x)
        XCTAssertEqual(post.kind, .post)
        XCTAssertEqual(post.body, "Remember Allah much.")
        XCTAssertEqual(post.sourceURL.absoluteString, "https://x.com/oursheikh/status/1999")
        XCTAssertEqual(post.imageURL?.absoluteString, "https://pbs.twimg.com/media/one.jpg")
        XCTAssertEqual(page.items.last?.isFeatured, true)
    }

    func testAPageOfItemsItCannotReadIsAnEmptyPageNotAFailure() throws {
        let json = #"{"items":[{"id":"telegram:1","source":"telegram"},{"id":"x:2"}],"nextCursor":"next"}"#
        let page = try JSONDecoder.darulIrfanServer().decode(OfficialFeedPage.self, from: Data(json.utf8))
        XCTAssertTrue(page.items.isEmpty)
        XCTAssertEqual(page.nextCursor, "next")
    }

    /// The page itself must still be a page: an answer of another shape is
    /// a failure, so the last page that was read stays on screen.
    func testAnAnswerThatIsNotAPageStillFails() {
        for json in [#"{"items":"none"}"#, #"{"nextCursor":"next"}"#, #"["items"]"#, "not json"] {
            XCTAssertThrowsError(try JSONDecoder.darulIrfanServer().decode(OfficialFeedPage.self, from: Data(json.utf8)), json)
        }
    }

    /// What the build keeps for a time without the network is read back
    /// whole, an X post among it.
    func testAPageIsWrittenAndReadBack() throws {
        let page = OfficialFeedPage(
            items: [post("x:1", .x, "On X.", day: 5), post("facebook:1", .facebook, "On Facebook.", day: 4)],
            nextCursor: "next"
        )
        // As the service writes an item it keeps: dates in whole seconds.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let written = try encoder.encode(page)
        XCTAssertEqual(try JSONDecoder.darulIrfanServer().decode(OfficialFeedPage.self, from: written), page)
    }

    // MARK: - The sources

    func testXIsASourceOfPosts() {
        XCTAssertEqual(OfficialFeedSource(rawValue: "x"), .x)
        XCTAssertNil(OfficialFeedSource(rawValue: "whatsapp"))
        XCTAssertTrue(post("x:1", .x, "Words", day: 1).isPost)
        XCTAssertTrue(post("facebook:1", .facebook, "Words", day: 1).isPost)
        for source in OfficialFeedSource.allCases where source != .x && source != .facebook {
            XCTAssertFalse(post("\(source.rawValue):1", source, "Words", day: 1).isPost, source.rawValue)
        }
    }

    /// The platform sends a later source only to a build that names it.
    func testTheFeedIsAskedForTheLaterSourcesByName() throws {
        let base = try XCTUnwrap(URL(string: "https://api.example.com"))
        let first = try XCTUnwrap(OfficialPlatformService.feedAddress(baseURL: base, cursor: nil))
        XCTAssertEqual(first.path, "/v1/feed")
        XCTAssertEqual(query(first), ["limit": "20", "also": "x"])

        let cursor = "0|2026-12-02T10:00:00Z|facebook:5"
        let next = try XCTUnwrap(OfficialPlatformService.feedAddress(baseURL: base, cursor: cursor))
        XCTAssertEqual(query(next), ["limit": "20", "also": "x", "cursor": cursor])
        XCTAssertEqual(OfficialFeedSource.askedByName, OfficialFeedSource.x.rawValue)
    }

    // MARK: - The list

    func testPostsListsBothAccounts() {
        let feed = [
            post("youtube:a", .youtube, "Bayan", day: 7),
            post("x:1", .x, "On X.", day: 6),
            post("facebook:1", .facebook, "On Facebook.", day: 5),
            post("announcement:1", .announcement, "Announcement", day: 4),
        ]
        XCTAssertEqual(ids(.posts, feed), ["update:x:1", "update:facebook:1"])
        XCTAssertEqual(ids(.all, feed), ["update:youtube:a", "update:x:1", "update:facebook:1", "update:announcement:1"])
        XCTAssertEqual(ids(.videos, feed), ["update:youtube:a"])
        XCTAssertEqual(ids(.articles, feed), [])
        XCTAssertTrue(UpdatesFilter.posts.includes(feed[1]))
        XCTAssertFalse(UpdatesFilter.posts.includes(feed[0]))
    }

    /// Posts are off for now (owner, 8 December 2026: "Remove Posts for
    /// now"): Updates offers no Posts filter and no filter lists a post,
    /// with the Markaz's articles standing in or not. The rest is listed
    /// as before.
    func testPostsAreOffForNow() {
        XCTAssertFalse(UpdatesFilter.showsPosts)
        XCTAssertEqual(UpdatesFilter.shown, [.all, .videos, .articles, .announcements])
        let feed = [
            post("youtube:a", .youtube, "Bayan", day: 7),
            post("x:1", .x, "On X.", day: 6),
            post("facebook:1", .facebook, "On Facebook.", day: 5),
            post("announcement:1", .announcement, "Announcement", day: 4),
        ]
        let standing = MarkazArticlesDocument(revision: 1, articles: [])
        for articles in [MarkazArticlesDocument.empty, standing] {
            func listed(_ filter: UpdatesFilter) -> [String] {
                UpdatesListing.entries(filter: filter, feed: feed, articles: articles, urdu: false, feedHasMore: false).map(\.id)
            }
            XCTAssertEqual(listed(.all), ["update:youtube:a", "update:announcement:1"])
            XCTAssertEqual(listed(.videos), ["update:youtube:a"])
            XCTAssertEqual(listed(.posts), [])
        }
    }

    /// An X post opens its sheet as a Facebook post does: the text alone
    /// when the title only repeats how it begins.
    func testAnXPostsTitleThatRepeatsItsWordsIsNotShownTwice() {
        let text = "The monthly gathering will be held at Dar-ul-Irfan on Sunday after Zuhr, with a special address."
        var cut = post("x:1", .x, text, day: 1)
        cut.title = "The monthly gathering will be held at Dar-ul-Irfan…"
        XCTAssertTrue(cut.titleRepeatsBody)
        var other = post("x:2", .x, text, day: 1)
        other.title = "Announcement"
        XCTAssertFalse(other.titleRepeatsBody)
    }

    // MARK: - The same words on both accounts

    func testWordsPostedOnBothAccountsAreListedOnce() {
        let words = "Zikr is the life of the heart. Whoever remembers Allah much finds peace in every state."
        let feed = [
            post("x:1", .x, "ZIKR is the life of the heart.   Whoever remembers Allah much finds peace in every state. https://t.example/abc", day: 6, hour: 11),
            post("youtube:a", .youtube, "Bayan", day: 6),
            post("facebook:1", .facebook, words, day: 6, hour: 9),
            post("x:2", .x, "A post written on X alone.", day: 5),
        ]
        XCTAssertEqual(UpdatesListing.withoutRepeatedPosts(feed).map(\.id), ["youtube:a", "facebook:1", "x:2"])
        XCTAssertEqual(ids(.posts, feed), ["update:facebook:1", "update:x:2"])
        XCTAssertEqual(ids(.all, feed), ["update:youtube:a", "update:facebook:1", "update:x:2"])
    }

    /// X cuts a long post short: its words are then the opening of the
    /// Facebook post's.
    func testAnXPostCutShortIsTheSamePost() {
        let whole = "The annual gathering at Dar-ul-Irfan Munara ended today with a special address and a collective dua for the whole Ummah, and the participants left for their homes."
        let cut = "The annual gathering at Dar-ul-Irfan Munara ended today with a special address…"
        let feed = [post("facebook:1", .facebook, whole, day: 6), post("x:1", .x, cut, day: 6, hour: 13)]
        XCTAssertEqual(UpdatesListing.withoutRepeatedPosts(feed).map(\.id), ["facebook:1"])
        // The other way about: the X post is the longer of the two.
        let reversed = [post("facebook:2", .facebook, cut, day: 6), post("x:2", .x, whole, day: 6, hour: 13)]
        XCTAssertEqual(UpdatesListing.withoutRepeatedPosts(reversed).map(\.id), ["facebook:2"])
    }

    func testPostsThatOnlyBeginAlikeBothStay() {
        let feed = [
            post("facebook:1", .facebook, "Jumma Mubarak to all the friends of the Silsila, near and far.", day: 6),
            post("x:1", .x, "Jumma Mubarak", day: 6, hour: 13),
            post("x:2", .x, "Jumma Mubarak to all the friends of the Silsila in North America.", day: 6, hour: 14),
        ]
        XCTAssertEqual(UpdatesListing.withoutRepeatedPosts(feed).map(\.id), ["facebook:1", "x:1", "x:2"])
    }

    func testTheSameWordsWrittenFarApartAreTwoPosts() {
        let words = "Jumma Mubarak to all the friends of the Silsila, near and far."
        let near = [post("facebook:1", .facebook, words, day: 4), post("x:1", .x, words, day: 6)]
        XCTAssertEqual(UpdatesListing.withoutRepeatedPosts(near).map(\.id), ["facebook:1"])
        let far = [post("facebook:1", .facebook, words, day: 4), post("x:1", .x, words, day: 6, hour: 13)]
        XCTAssertEqual(UpdatesListing.withoutRepeatedPosts(far).map(\.id), ["facebook:1", "x:1"])
        let earlier = [post("x:1", .x, words, day: 2), post("facebook:1", .facebook, words, day: 4)]
        XCTAssertEqual(UpdatesListing.withoutRepeatedPosts(earlier).map(\.id), ["facebook:1"])
    }

    /// Only an X post gives way, and only to a Facebook post.
    func testNothingElseIsTakenOut() {
        let words = "Jumma Mubarak to all the friends of the Silsila, near and far."
        let feed = [
            post("x:1", .x, words, day: 6),
            post("x:2", .x, words, day: 6),
            post("announcement:1", .announcement, words, day: 6),
            post("youtube:a", .youtube, words, day: 6),
        ]
        XCTAssertEqual(UpdatesListing.withoutRepeatedPosts(feed), feed)
        let twice = [post("facebook:1", .facebook, words, day: 6), post("facebook:2", .facebook, words, day: 6)]
        XCTAssertEqual(UpdatesListing.withoutRepeatedPosts(twice), twice)
        XCTAssertEqual(UpdatesListing.withoutRepeatedPosts([]), [])
    }

    func testWordsAreComparedWithoutLinksCapitalsAndSpacing() {
        XCTAssertEqual(
            UpdatesListing.postWords(post("x:1", .x, "  Read  MORE:\nhttps://example.org/a  http://example.org/b on the site…", day: 1)),
            "read more: on the site"
        )
        // A post without a text is compared by its title.
        var titled = post("x:2", .x, "", day: 1)
        titled.body = nil
        titled.title = "Only A Title."
        XCTAssertEqual(UpdatesListing.postWords(titled), "only a title")
        XCTAssertTrue(UpdatesListing.sameWords("jumma mubarak", "jumma mubarak"))
        XCTAssertFalse(UpdatesListing.sameWords("jumma mubarak", "jumma mubarak to all"))
        let forty = String(repeating: "a", count: UpdatesListing.repeatedPostOpening)
        XCTAssertTrue(UpdatesListing.sameWords(forty, forty + " and more"))
        XCTAssertFalse(UpdatesListing.sameWords(String(forty.dropLast()), forty + " and more"))
    }

    // MARK: - Fixtures

    private func post(_ id: String, _ source: OfficialFeedSource, _ words: String, day: Int, hour: Int = 12) -> OfficialFeedItem {
        OfficialFeedItem(
            id: id,
            source: source,
            kind: source == .youtube ? .video : .post,
            title: words,
            body: words,
            sourceURL: URL(string: "https://example.org/post") ?? URL(fileURLWithPath: "/"),
            imageURL: nil,
            videoID: nil,
            publishedAt: date(day: day, hour: hour),
            isFeatured: false
        )
    }

    private func date(day: Int, hour: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)) ?? .distantPast
    }

    /// What a filter lists with posts on, as when they come back.
    private func ids(_ filter: UpdatesFilter, _ feed: [OfficialFeedItem]) -> [String] {
        UpdatesListing.entries(filter: filter, feed: feed, articles: .empty, urdu: false, feedHasMore: false, showsPosts: true).map(\.id)
    }

    private func query(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
    }
}
