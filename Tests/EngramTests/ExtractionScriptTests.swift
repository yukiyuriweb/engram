import WebKit
import XCTest
@testable import Engram

/// Runs the real extraction script and bundled Defuddle against small HTML fixtures.
@MainActor
final class ExtractionScriptTests: XCTestCase {
    private final class LoadWaiter: NSObject, WKNavigationDelegate {
        let finished: XCTestExpectation
        init(_ finished: XCTestExpectation) { self.finished = finished }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished.fulfill() }
    }

    private struct Payload: Decodable {
        struct Counts: Decodable {
            let headings: Int
            let images: Int
            let embeds: Int
        }

        let content: String
        let counts: Counts
    }

    private func extract(body: String) async throws -> Payload {
        let filler = String(repeating: "This paragraph gives the article enough prose to be detected. ", count: 8)
        let html = """
        <!DOCTYPE html><html><head><title>Fixture</title></head><body>
        <article><div class="article-body"><p>\(filler)</p>\(body)</div></article>
        </body></html>
        """
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800))
        let waiter = LoadWaiter(expectation(description: "load"))
        webView.navigationDelegate = waiter
        webView.loadHTMLString(html, baseURL: URL(string: "https://engram.invalid/"))
        await fulfillment(of: [waiter.finished], timeout: 20)

        let defuddle = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/defuddle.full.js")
        _ = try await webView.evaluateJavaScript(
            String(contentsOf: defuddle, encoding: .utf8), in: nil, contentWorld: .defaultClient
        )
        let raw = try await webView.callAsyncJavaScript(
            ArticleExtractor.extractScript, arguments: [:], in: nil, contentWorld: .defaultClient
        )
        let json = try XCTUnwrap(raw as? String)
        let residue = try await webView.evaluateJavaScript(
            "document.body.textContent.includes('engram-trailing-marker')", in: nil, contentWorld: .defaultClient
        ) as? Bool
        XCTAssertEqual(residue, false, "Temporary markers must be removed from the live page")
        return try JSONDecoder().decode(Payload.self, from: Data(json.utf8))
    }

    func testTrailingHeadingFollowedOnlyByImageIsKept() async throws {
        let result = try await extract(body: """
        <h3>First section</h3><p>Some text in the first section.</p>
        <h3>Last section</h3>
        <figure><a href="https://engram.invalid/a.png"><img src="https://engram.invalid/a.png" width="620" height="400" alt="chart"></a><figcaption></figcaption></figure>
        """)
        XCTAssertEqual(result.counts.headings, 2)
        XCTAssertTrue(result.content.contains("### Last section"), result.content)
        let heading = try XCTUnwrap(result.content.range(of: "### Last section"))
        let image = try XCTUnwrap(result.content.range(of: "![chart]"))
        XCTAssertLessThan(heading.lowerBound, image.lowerBound)
        XCTAssertFalse(result.content.contains("engram-trailing-marker"))
    }

    func testTwitterShareButtonIsNotCountedAsEmbed() async throws {
        let button = #"<iframe class="twitter-share-button" src="https://platform.twitter.com/widgets/tweet_button.html#lang=ja"></iframe>"#
        let tweet = #"<iframe src="https://platform.twitter.com/embed/Tweet.html?id=1234567890"></iframe>"#
        let shareOnly = try await extract(body: button)
        XCTAssertEqual(shareOnly.counts.embeds, 0)
        let withTweet = try await extract(body: button + tweet)
        XCTAssertEqual(withTweet.counts.embeds, 1)
    }
}
