import XCTest

/// Shorten link (Arpit, 2026-12-14; TinyURL, Plus). LinkShortenerTest.kt
/// pins Android's twin.
final class LinkShortenerTests: XCTestCase {
    let long = "https://www.example.com/articles/2026/12/a-very-long-path?id=123"

    func testOffersTheLongLinkTheMessageEndsOn() {
        XCTAssertEqual(LinkShortener.linkToShorten(before: "look " + long)?.link, long)
        let spaced = LinkShortener.linkToShorten(before: "look \(long) ")
        XCTAssertEqual(spaced?.link, long)
        XCTAssertEqual(spaced?.trailing, " ")
        let dotted = LinkShortener.linkToShorten(before: "see \(long).")
        XCTAssertEqual(dotted?.link, long)
        XCTAssertEqual(dotted?.trailing, ".")
        XCTAssertEqual(LinkShortener.linkToShorten(before: "www.example.com/a/really/long/path/here/ok")?.link,
                       "www.example.com/a/really/long/path/here/ok")
    }

    func testLeavesShortAndShortenedLinksAndPlainText() {
        XCTAssertNil(LinkShortener.linkToShorten(before: "https://apple.com"))
        XCTAssertNil(LinkShortener.linkToShorten(before: "https://tinyurl.com/2p8abcd9k-and-some-more-x"))
        XCTAssertNil(LinkShortener.linkToShorten(before: "\(long) and then words"))
        XCTAssertNil(LinkShortener.linkToShorten(before: "no links here at all, just a long sentence"))
        XCTAssertNil(LinkShortener.linkToShorten(before: ""))
    }

    func testRequestEncodesTheWholeLink() throws {
        // The link's own = must be encoded too, or TinyURL keeps "?b%3D1".
        let url = try XCTUnwrap(LinkShortener.requestURL(for: "https://a.com/x?b=1&c=2+3#top"))
        XCTAssertEqual(url.absoluteString,
                       "https://tinyurl.com/api-create.php?url=https%3A%2F%2Fa.com%2Fx%3Fb%3D1%26c%3D2%2B3%23top")
        let www = try XCTUnwrap(LinkShortener.requestURL(for: "www.a.com/x"))
        XCTAssertEqual(www.absoluteString, "https://tinyurl.com/api-create.php?url=https%3A%2F%2Fwww.a.com%2Fx")
    }

    func testParsesOnlyAShortLink() {
        XCTAssertEqual(LinkShortener.parse("https://tinyurl.com/2p8abcd9\n"), "https://tinyurl.com/2p8abcd9")
        XCTAssertEqual(LinkShortener.parse("http://tinyurl.com/abc"), "https://tinyurl.com/abc")
        XCTAssertNil(LinkShortener.parse("Error"))
        XCTAssertNil(LinkShortener.parse("<html>…</html>"))
    }

    func testCopiedLink() {
        XCTAssertEqual(LinkShortener.copiedLink("  \(long)\n"), long)
        XCTAssertNil(LinkShortener.copiedLink("two words"))
        XCTAssertNil(LinkShortener.copiedLink(nil))
    }

    func testShortenIsPlus() {
        XCTAssertFalse(Entitlements.allows(plan: "free", "shorten"))
        XCTAssertTrue(Entitlements.allows(plan: "plus", "shorten"))
        XCTAssertEqual(Entitlements.title("shorten"), "Shorten link")
    }
}
