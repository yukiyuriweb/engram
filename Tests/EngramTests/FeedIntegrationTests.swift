import Foundation
import XCTest
@testable import Engram

final class FeedIntegrationTests: XCTestCase {
    @MainActor
    func testLegacyStateWithoutFeedsLoadsCleanly() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EngramFeedTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let stateURL = dir.appendingPathComponent("state.json")
        let legacy = """
        {"progress":{},"recentTomeIDs":[],"fontSize":16}
        """
        try Data(legacy.utf8).write(to: stateURL)

        let stateStore = ReadingStateStore(fileURL: stateURL)
        let store = EngramStore(rootURL: dir, readingState: stateStore)
        XCTAssertTrue(store.feeds.isEmpty)
        XCTAssertTrue(store.feedArticles.isEmpty)
    }

    @MainActor
    func testUnsubscribeAndMergeDoNotDeleteSavedArticles() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EngramFeedTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let saved = try ArticleBundleStore.save(
            metadata: ArticleMetadata(
                id: "feed1234",
                title: "Saved From Feed",
                url: "https://example.com/post",
                author: [],
                site: "example.com",
                published: nil,
                saved: Date(),
                conversion: .ok,
                missing: []
            ),
            body: "# Body",
            root: dir
        )

        let stateStore = ReadingStateStore(fileURL: dir.appendingPathComponent("state.json"))
        let store = EngramStore(rootURL: dir, readingState: stateStore)
        let feedURL = "https://example.com/feed.xml"
        store.mergeFeed(
            ParsedFeed(
                title: "Example",
                siteURL: "https://example.com",
                items: [ParsedItem(id: "1", title: "Post", link: "https://example.com/post", date: Date())]
            ),
            into: feedURL
        )
        store.unsubscribeFeed(feedURL)

        XCTAssertTrue(store.feedArticles.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.fileURL.path))
    }
}
