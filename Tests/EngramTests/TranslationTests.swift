import XCTest
@testable import Engram

final class TranslationTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("EngramTranslationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    private func save(id: String, title: String, body: String, assets: [(fileName: String, data: Data)] = []) throws -> SavedArticleBundle {
        try ArticleBundleStore.save(
            metadata: ArticleMetadata(
                id: id, title: title, url: "https://example.com/\(id)", author: ["Dana"], site: "example.com",
                published: nil, saved: Date(timeIntervalSince1970: 1_798_358_400), conversion: .ok, missing: []
            ),
            body: body, assets: assets, root: tempRoot
        )
    }

    /// Returns the document between the prompt's markers.
    private static func document(in prompt: String) -> String {
        let start = prompt.range(of: "<<<DOCUMENT\n")!.upperBound
        let end = prompt.range(of: "\nDOCUMENT>>>", options: .backwards)!.lowerBound
        return String(prompt[start..<end])
    }

    func testProtectedBlocksRoundTrip() {
        let source = """
        Intro with ```inline``` code.

        ````md
        ```swift
        let a = 1


        let b = 2
        ```
        ````

        - item

            ~~~
            indented
            ~~~

        $$
        x^2
        $$

        $$y$$ stays inline.
        """
        let (text, blocks) = ArticleTranslator.protectBlocks(in: source)
        XCTAssertEqual(blocks.count, 3)
        XCTAssertFalse(text.contains("let a"))
        XCTAssertFalse(text.contains("x^2"))
        XCTAssertTrue(text.contains("$$y$$ stays inline."))
        XCTAssertEqual(ArticleTranslator.restoreBlocks(in: text, blocks: blocks), source)
    }

    func testSplitKeepsEveryParagraphInOrder() {
        let paragraphs = (0..<20).map { "Paragraph \($0) " + String(repeating: "x", count: 40) }
        let chunks = ArticleTranslator.split(paragraphs.joined(separator: "\n\n"), maxLength: 200)
        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 200 })
        XCTAssertEqual(chunks.joined(separator: "\n\n"), paragraphs.joined(separator: "\n\n"))
    }

    func testTranslateKeepsCodeAndSplitsOffTitle() async throws {
        let article = try save(id: "1111aaaa", title: "Hello", body: "Text.\n\n```swift\nlet x = 1\n```\n\n## Part")
        let result = try await ArticleTranslator.translate(article) { prompt in
            let document = Self.document(in: prompt)
            XCTAssertFalse(prompt.contains("let x = 1"))
            return document.replacingOccurrences(of: "Hello", with: "こんにちは")
                .replacingOccurrences(of: "Text.", with: "本文。")
        }
        XCTAssertEqual(result.metadata.title, "こんにちは")
        XCTAssertEqual(result.body, "本文。\n\n```swift\nlet x = 1\n```\n\n## Part")
        XCTAssertEqual(result.metadata.translationOf, "1111aaaa")
        XCTAssertNotEqual(result.metadata.id, "1111aaaa")
        XCTAssertEqual(result.metadata.id.count, 8)
        XCTAssertEqual(result.metadata.conversion, .ok)
    }

    func testDroppedCodeBlockIsReportedAsPartial() async throws {
        let article = try save(id: "1111aaaa", title: "Hello", body: "Text.\n\n```swift\nlet x = 1\n```")
        let result = try await ArticleTranslator.translate(article) { _ in "# こんにちは\n\n本文。" }
        XCTAssertEqual(result.metadata.conversion, .partial)
        XCTAssertTrue(result.metadata.missing.contains("code_block: 1"))
    }

    func testTokenMovedIntoSentenceIsStillRestored() async throws {
        let article = try save(id: "1111aaaa", title: "Hello", body: "Text.\n\n```swift\nlet x = 1\n```")
        let result = try await ArticleTranslator.translate(article) { _ in "# こんにちは\n\n本文 ⟦BLOCK-0⟧" }
        XCTAssertTrue(result.body.contains("\n\n```swift\nlet x = 1\n```"))
        XCTAssertEqual(result.metadata.conversion, .ok)
    }

    func testLostTitleHeadingIsRetried() async throws {
        actor Counter { var count = 0; func next() -> Int { count += 1; return count } }
        let counter = Counter()
        let article = try save(id: "1111aaaa", title: "Hello", body: "Text.")
        let result = try await ArticleTranslator.translate(article) { _ in
            await counter.next() == 1 ? "## こんにちは\n\n本文。" : "# こんにちは\n\n本文。"
        }
        XCTAssertEqual(result.metadata.title, "こんにちは")
    }

    func testEmptyResponseThrows() async throws {
        let article = try save(id: "1111aaaa", title: "Hello", body: "Text.")
        do {
            _ = try await ArticleTranslator.translate(article) { _ in "" }
            XCTFail("Expected an error")
        } catch {}
    }

    func testTranslationBundleIsSelfContainedAndLeavesOriginalAlone() async throws {
        let image = Data([1, 2, 3])
        let article = try save(id: "1111aaaa", title: "Hello", body: "![a](./assets/01.png)", assets: [("01.png", image)])
        try FileManager.default.createDirectory(at: article.assetsURL.appendingPathComponent("sub"), withIntermediateDirectories: true)
        let before = try Data(contentsOf: article.fileURL)
        let result = try await ArticleTranslator.translate(article) { Self.document(in: $0) }
        let saved = try ArticleBundleStore.saveTranslation(metadata: result.metadata, body: result.body, of: article, root: tempRoot)

        XCTAssertNotEqual(saved.folderURL, article.folderURL)
        XCTAssertEqual(try Data(contentsOf: saved.assetsURL.appendingPathComponent("01.png")), image)
        XCTAssertEqual(try Data(contentsOf: article.fileURL), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.assetsURL.appendingPathComponent("sub").path))
        let loaded = try ArticleBundleStore.load(fileURL: saved.fileURL)
        XCTAssertEqual(loaded.metadata.translationOf, "1111aaaa")
        XCTAssertEqual(loaded.metadata.language, "ja")
        XCTAssertFalse(ArticleTranslator.canTranslate(loaded))
    }

    func testAppendAfterInsertsNextToOriginal() throws {
        let a = try save(id: "1111aaaa", title: "A", body: "a")
        let b = try save(id: "2222bbbb", title: "B", body: "b")
        let t = try save(id: "3333cccc", title: "A-ja", body: "t")
        var tome = try TomeStore.create(title: "My Tome", root: tempRoot)
        tome = try TomeStore.append(article: a, to: tome)
        tome = try TomeStore.append(article: b, to: tome)
        tome = try TomeStore.append(article: t, to: tome, after: "1111aaaa")
        XCTAssertEqual(tome.entries.compactMap(\.articleID), ["1111aaaa", "3333cccc", "2222bbbb"])

        // Falls back to the end when the original is not listed.
        tome = try TomeStore.remove(articleID: "3333cccc", from: tome)
        tome = try TomeStore.append(article: t, to: tome, after: "ffffffff")
        XCTAssertEqual(tome.entries.compactMap(\.articleID), ["1111aaaa", "2222bbbb", "3333cccc"])
    }

    /// Runs the real `agy`; opt in with ENGRAM_LIVE_AGY=1.
    func testLiveTranslation() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ENGRAM_LIVE_AGY"] == "1")
        let article = try save(id: "1111aaaa", title: "The Actor Model", body: """
        Actors protect *mutable state*. See [the proposal](https://example.com/a).

        ```swift
        actor Counter {}
        ```

        ## Isolation

        | Kind | Isolated |
        | --- | --- |
        | actor | yes |
        """)
        let result = try await ArticleTranslator.translate(article)
        print(result.metadata.title, result.body, separator: "\n")
        XCTAssertEqual(result.metadata.missing, [])
        XCTAssertNotNil(result.metadata.title.range(of: #"\p{Katakana}"#, options: .regularExpression))
    }
}
