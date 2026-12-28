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

    @MainActor
    func testKeptReadFeedKeysLifecycle() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EngramFeedTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let stateStore = ReadingStateStore(fileURL: dir.appendingPathComponent("state.json"))
        let store = EngramStore(rootURL: dir, readingState: stateStore)
        let prevUnreadOnly = store.feedUnreadOnly
        defer { store.feedUnreadOnly = prevUnreadOnly }
        store.feedUnreadOnly = true
        store.sidebarSelection = .allFeeds

        let feedA = "https://a.example.com/feed.xml"
        let feedB = "https://b.example.com/feed.xml"
        store.mergeFeed(
            ParsedFeed(
                title: "A",
                siteURL: "https://a.example.com",
                items: [ParsedItem(id: "a1", title: "A1", link: "https://a.example.com/1", date: Date())]
            ),
            into: feedA
        )
        store.mergeFeed(
            ParsedFeed(
                title: "B",
                siteURL: "https://b.example.com",
                items: [ParsedItem(id: "b1", title: "B1", link: "https://b.example.com/1", date: Date())]
            ),
            into: feedB
        )
        let keyA = try XCTUnwrap(store.feedArticles.first(where: { $0.feed == feedA })?.key)
        let keyB = try XCTUnwrap(store.feedArticles.first(where: { $0.feed == feedB })?.key)

        // Marking read keeps rows visible in the current view.
        store.setFeedArticleRead(keyA, true)
        store.setFeedArticleRead(keyB, true)
        store.selectedFeedArticleKey = nil
        XCTAssertEqual(Set(store.visibleFeedArticles.map(\.key)), [keyA, keyB])

        // Marking all read in feedB removes only feedB's kept key.
        store.markAllFeedArticlesRead(feedURL: feedB)
        XCTAssertEqual(store.visibleFeedArticles.map(\.key), [keyA])

        // Switching sidebar selection clears kept read keys.
        store.sidebarSelection = .allArticles
        store.sidebarSelection = .allFeeds
        XCTAssertTrue(store.visibleFeedArticles.isEmpty)

        // Marking unread then read, followed by toggling unread-only, clears kept read keys.
        store.setFeedArticleRead(keyA, false)
        store.setFeedArticleRead(keyA, true)
        XCTAssertEqual(store.visibleFeedArticles.map(\.key), [keyA])
        store.feedUnreadOnly = false
        store.feedUnreadOnly = true
        XCTAssertTrue(store.visibleFeedArticles.isEmpty)

        // Unsubscribing a feed clears its kept read key without disturbing others.
        store.setFeedArticleRead(keyA, false)
        store.setFeedArticleRead(keyA, true)
        store.setFeedArticleRead(keyB, false)
        store.setFeedArticleRead(keyB, true)
        store.unsubscribeFeed(feedB)
        XCTAssertEqual(store.visibleFeedArticles.map(\.key), [keyA])
    }

    @MainActor
    func testFeedArticleReadAtSingleSourceOfTruthAndLegacyMigration() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        // Legacy JSON with `read: true` migrates to `readAt = .distantPast`.
        let legacyJSON = """
        {"id":"1","feed":"https://example.com/feed.xml","title":"Legacy","link":"https://example.com/1","date":"2026-12-28T00:00:00Z","read":true}
        """
        let migrated = try decoder.decode(FeedArticle.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(migrated.read)
        XCTAssertEqual(migrated.readAt, .distantPast)

        // Encoding persists `readAt` and omits any redundant `read` boolean flag.
        let encoded = try encoder.encode(migrated)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(obj["read"])
        XCTAssertNotNil(obj["readAt"])

        // Unread article has nil readAt and omits both keys when encoded.
        let unread = FeedArticle(
            id: "2",
            feed: "https://example.com/feed.xml",
            title: "Unread",
            link: "https://example.com/2",
            date: Date(),
            readAt: nil
        )
        XCTAssertFalse(unread.read)
        let unreadObj = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(unread)) as? [String: Any])
        XCTAssertNil(unreadObj["read"])
        XCTAssertNil(unreadObj["readAt"])

        // markAllFeedArticlesRead preserves original readAt of already-read items.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EngramFeedTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let stateStore = ReadingStateStore(fileURL: dir.appendingPathComponent("state.json"))
        let store = EngramStore(rootURL: dir, readingState: stateStore)
        let feedURL = "https://example.com/feed.xml"
        store.mergeFeed(
            ParsedFeed(
                title: "Example",
                siteURL: "https://example.com",
                items: [
                    ParsedItem(id: "a", title: "A", link: "https://example.com/a", date: Date()),
                    ParsedItem(id: "b", title: "B", link: "https://example.com/b", date: Date()),
                ]
            ),
            into: feedURL
        )
        let keyA = feedURL + "\na"
        let keyB = feedURL + "\nb"
        store.setFeedArticleRead(keyA, true)
        let firstReadAt = try XCTUnwrap(store.feedArticles.first(where: { $0.key == keyA })?.readAt)
        store.markAllFeedArticlesRead(feedURL: nil)
        XCTAssertEqual(store.feedArticles.first(where: { $0.key == keyA })?.readAt, firstReadAt)
        XCTAssertNotNil(store.feedArticles.first(where: { $0.key == keyB })?.readAt)
        store.setFeedArticleRead(keyB, false)
        XCTAssertNil(store.feedArticles.first(where: { $0.key == keyB })?.readAt)
    }

    @MainActor
    func testMarkFeedArticleReadOnLeaveRespectsManualUnread() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("EngramFeedTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let stateStore = ReadingStateStore(fileURL: dir.appendingPathComponent("state.json"))
        let store = EngramStore(rootURL: dir, readingState: stateStore)
        let feedURL = "https://example.com/feed.xml"
        store.mergeFeed(
            ParsedFeed(
                title: "Example",
                siteURL: "https://example.com",
                items: [
                    ParsedItem(id: "a", title: "A", link: "https://example.com/a", date: Date()),
                    ParsedItem(id: "b", title: "B", link: "https://example.com/b", date: Date()),
                ]
            ),
            into: feedURL
        )
        let keyA = feedURL + "\na"
        let keyB = feedURL + "\nb"

        // Leaving an unread article normally marks it read.
        store.markFeedArticleReadOnLeave(keyA)
        XCTAssertNotNil(store.feedArticles.first(where: { $0.key == keyA })?.readAt)

        // Manually marking unread prevents leaving from immediately marking it read again.
        store.setFeedArticleRead(keyB, true)
        store.setFeedArticleRead(keyB, false)
        store.markFeedArticleReadOnLeave(keyB)
        XCTAssertNil(store.feedArticles.first(where: { $0.key == keyB })?.readAt)
    }
}
