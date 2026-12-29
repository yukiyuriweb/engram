import Foundation
import XCTest
@testable import Engram

final class ConversionTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("EngramTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testURLNormalizationAndDeterministicID() {
        let a = URLNormalizer.normalize("https://Example.com/post?id=123&utm_source=x&utm_medium=social#top")
        let b = URLNormalizer.normalize("https://example.com/post?id=123")
        let c = URLNormalizer.normalize("https://example.com/post?id=456")

        XCTAssertEqual(a, "https://example.com/post?id=123")
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
        XCTAssertNil(URLNormalizer.normalize("javascript:alert(1)"))

        let id1 = URLNormalizer.deterministicID(for: a!)
        let id2 = URLNormalizer.deterministicID(for: b!)
        let id3 = URLNormalizer.deterministicID(for: c!)
        XCTAssertEqual(id1.count, 8)
        XCTAssertEqual(id1, id2)
        XCTAssertNotEqual(id1, id3)
    }

    func testBundleSaveAndNoCollisionOnSameTitle() throws {
        let savedAt = Date(timeIntervalSince1970: 1_798_358_400) // 2026-12-27
        let meta1 = ArticleMetadata(
            id: URLNormalizer.deterministicID(for: "https://example.com/1"),
            title: "Same Title",
            url: "https://example.com/1",
            author: [],
            site: nil,
            published: nil,
            saved: savedAt,
            conversion: .ok,
            missing: []
        )
        let meta2 = ArticleMetadata(
            id: URLNormalizer.deterministicID(for: "https://example.com/2"),
            title: "Same Title",
            url: "https://example.com/2",
            author: ["Alice"],
            site: "example.com",
            published: "2026-12-20",
            saved: savedAt,
            conversion: .ok,
            missing: []
        )

        let b1 = try ArticleBundleStore.save(
            metadata: meta1,
            body: "# Hello\n\n![img](./assets/01.png)",
            assets: [(fileName: "01.png", data: Data([0x89, 0x50, 0x4E, 0x47]))],
            root: tempRoot
        )
        let b2 = try ArticleBundleStore.save(metadata: meta2, body: "# Second", root: tempRoot)

        XCTAssertNotEqual(b1.folderURL, b2.folderURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: b1.assetsURL.appendingPathComponent("01.png").path))

        // Empty fields must be omitted from frontmatter.
        let raw1 = try String(contentsOf: b1.fileURL, encoding: .utf8)
        XCTAssertFalse(raw1.contains("author:"))
        XCTAssertFalse(raw1.contains("published:"))
        XCTAssertFalse(raw1.contains("site:"))
        XCTAssertFalse(raw1.contains("missing:"))

        // Round-trip load preserves metadata with populated fields.
        let loaded2 = try ArticleBundleStore.load(fileURL: b2.fileURL)
        XCTAssertEqual(loaded2.metadata.id, meta2.id)
        XCTAssertEqual(loaded2.metadata.title, "Same Title")
        XCTAssertEqual(loaded2.metadata.author, ["Alice"])
        XCTAssertEqual(loaded2.metadata.site, "example.com")
        XCTAssertEqual(loaded2.metadata.published, "2026-12-20")
        XCTAssertEqual(loaded2.metadata.conversion, .ok)
    }

    func testStructureInspectorAndMissingDetection() {
        let md = """
        # Title

        ## Section

        > [!NOTE]
        > Callout body

        ```swift
        let x = 1
        print(x)
        ```

        | Col A | Col B |
        | --- | --- |
        | 1 | 2 |

        Inline math $E = mc^2$ here.

        ![pic](./assets/01.png)

        > Tweet body
        >
        > https://x.com/user/status/1234567890

        [Video](https://www.youtube.com/watch?v=dQw4w9WgXcQ)

        https://www.youtube.com/watch?v=dQw4w9WgXcQ
        """

        let counts = MarkdownStructureInspector.inspect(md)
        XCTAssertEqual(counts.headings, 2)
        XCTAssertEqual(counts.codeBlocks, 1)
        XCTAssertEqual(counts.codeContents, ["let x = 1\nprint(x)"])
        XCTAssertEqual(counts.tables, 1)
        XCTAssertEqual(counts.math, 1)
        XCTAssertEqual(counts.images, 1)
        XCTAssertEqual(counts.embeds, 2)

        // Matching counts produce no missing entries.
        XCTAssertTrue(StructureCounts.compare(source: counts, markdown: counts).isEmpty)

        // Dropped math, altered code, and failed image download produce missing entries -> partial.
        var degradedSource = counts
        degradedSource.math = 2
        degradedSource.codeContents = ["let x = 2\nprint(x)"]
        let missing = StructureCounts.compare(source: degradedSource, markdown: counts, failedImageCount: 1)
        XCTAssertTrue(missing.contains("math: 1"))
        XCTAssertTrue(missing.contains("code_content_mismatch: 1"))
        XCTAssertTrue(missing.contains("image_download: 1"))
    }

    func testUnmatchedDollarInLongLineDoesNotHang() {
        let longLine = String(repeating: "a", count: 5000) + " $price " + String(repeating: "b", count: 5000)
        let counts = MarkdownStructureInspector.inspect(longLine)
        XCTAssertEqual(counts.math, 0)
    }

    func testExtractTitlePrefersOGTitleAndDecodesEntities() {
        let html = """
        <html><head>
        <title>Fallback &amp; Title</title>
        <meta property="og:title" content="OG &quot;Article&quot; Title">
        </head></html>
        """
        XCTAssertEqual(ArticleExtractor.extractTitle(from: html), "OG \"Article\" Title")
        XCTAssertEqual(ArticleExtractor.extractTitle(from: "<title>Only &amp; Title</title>"), "Only & Title")
        XCTAssertEqual(ArticleExtractor.extractTitle(from: "<title>Push 3 &#x2013; it&#39;s &amp;lt; &#38;lt;</title>"), "Push 3 \u{2013} it's &lt; &lt;")
    }

    func testYouTubeImageSyntaxRewritesToStandaloneEmbedURL() {
        let md = "Intro\n\n![](https://www.youtube.com/watch?v=S37PBC_Cvj4)\n\nOutro"
        let rewritten = ArticleExtractor.rewriteYouTubeImageSyntax(in: md)
        XCTAssertFalse(rewritten.contains("![]("))
        XCTAssertTrue(rewritten.contains("https://www.youtube.com/watch?v=S37PBC_Cvj4"))
        XCTAssertEqual(MarkdownStructureInspector.inspect(rewritten).embeds, 1)
        XCTAssertEqual(MarkdownStructureInspector.inspect(rewritten).images, 0)
    }

    func testNumericInlineMathIsCountedAndRenderedButPricesAreNot() {
        // Zenn renders `$0.5$` as math, so counting it as a price reported a false "math: 1".
        XCTAssertEqual(MarkdownStructureInspector.inspect("At $0.5$ on the axis, $N$ grows.").math, 2)
        XCTAssertEqual(MarkdownStructureInspector.inspect("Between $5,$6 and $7.").math, 0)
        XCTAssertEqual(MarkdownStructureInspector.inspect("Between $100$200.").math, 0)

        // A price's "closing" `$` may open real math, as the renderer already assumes.
        XCTAssertEqual(MarkdownStructureInspector.inspect("Between $5,$6$.").math, 1)
        XCTAssertTrue(MarkdownHTMLRenderer.renderInline("Between $5,$6$.").contains("data-tex=\"6\""))

        XCTAssertTrue(MarkdownHTMLRenderer.renderInline("At $0.5$ on the axis.").contains("data-tex=\"0.5\""))
        XCTAssertFalse(MarkdownHTMLRenderer.renderInline("Between $5,$6 and $7.").contains("data-tex="))
    }

    func testRawIframeOutsideCodeIsReportedAsMissing() {
        let raw = MarkdownStructureInspector.inspect("Text\n\n<iframe src=\"https://a.example/\"></iframe><iframe src=\"https://b.example/\"></iframe>")
        XCTAssertEqual(StructureCounts.compare(source: StructureCounts(), markdown: raw), ["raw_iframe: 2"])
        let code = MarkdownStructureInspector.inspect("```html\n<iframe src=\"https://a.example/\"></iframe>\n```")
        XCTAssertEqual(code.rawIframes, 0)
        let inline = MarkdownStructureInspector.inspect("Use `<iframe src=\"x\">` here. <p><iframe src=\"https://a.example/\"></iframe></p>")
        XCTAssertEqual(inline.rawIframes, 1)
    }

    func testMultilineDisplayMathIsCounted() {
        let md = """
        Before

        $$
        x = 1
        y = 2
        $$

        After
        """
        XCTAssertEqual(MarkdownStructureInspector.inspect(md).math, 1)
    }

    func testQuotedTableAndCollapsedBlankLinesInCode() {
        let md = """
        > | A | B |
        > | --- | --- |
        > | 1 | 2 |

        ```python
        def a():
            return 1

        def b():
            return 2
        ```
        """
        let counts = MarkdownStructureInspector.inspect(md)
        XCTAssertEqual(counts.tables, 1)

        var source = counts
        source.codeContents = ["def a():\n    return 1\n\n\ndef b():\n    return 2"]
        XCTAssertTrue(StructureCounts.compare(source: source, markdown: counts).isEmpty)

        // Shared leading margin removed by Defuddle/Turndown is treated as equivalent.
        source.codeContents = ["    def a():\n        return 1\n\n    def b():\n        return 2"]
        XCTAssertTrue(StructureCounts.compare(source: source, markdown: counts).isEmpty)
    }

    func testRefetchDoesNotOverwriteWithWorseResult() throws {
        let now = Date()
        let okMeta = ArticleMetadata(
            id: "abcd1234",
            title: "Original",
            url: "https://example.com/article",
            author: [],
            site: "example.com",
            published: nil,
            saved: now,
            conversion: .ok,
            missing: []
        )
        let original = try ArticleBundleStore.save(metadata: okMeta, body: "# Original Body", root: tempRoot)

        // Worse status: ok -> partial
        var partialMeta = okMeta
        partialMeta.conversion = .partial
        partialMeta.missing = ["math: 1"]
        let kept = try ArticleBundleStore.replaceIfNotWorse(
            existing: original,
            newMetadata: partialMeta,
            newBody: "# Worse Body"
        )
        XCTAssertNil(kept)
        let after = try ArticleBundleStore.load(fileURL: original.fileURL)
        XCTAssertEqual(after.body, "# Original Body")
        XCTAssertEqual(after.metadata.conversion, .ok)

        // Same status (ok) replaces safely.
        let updated = try ArticleBundleStore.replaceIfNotWorse(
            existing: original,
            newMetadata: okMeta,
            newBody: "# Better Body"
        )
        XCTAssertNotNil(updated)
        let afterUpdate = try ArticleBundleStore.load(fileURL: original.fileURL)
        XCTAssertEqual(afterUpdate.body, "# Better Body")
    }
}
