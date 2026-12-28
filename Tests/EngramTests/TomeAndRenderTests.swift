import Foundation
import XCTest
@testable import Engram

final class TomeAndRenderTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("EngramPhase2Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testTomeEditsPreserveHandwrittenNotesAndHeadings() throws {
        let now = Date(timeIntervalSince1970: 1_798_358_400)
        let a = try ArticleBundleStore.save(
            metadata: ArticleMetadata(
                id: "1111aaaa",
                title: "First Article",
                url: "https://example.com/1",
                author: [],
                site: "example.com",
                published: nil,
                saved: now,
                conversion: .ok,
                missing: []
            ),
            body: "# First",
            root: tempRoot
        )
        let b = try ArticleBundleStore.save(
            metadata: ArticleMetadata(
                id: "2222bbbb",
                title: "Second Article",
                url: "https://example.com/2",
                author: [],
                site: "example.com",
                published: nil,
                saved: now,
                conversion: .ok,
                missing: []
            ),
            body: "# Second",
            root: tempRoot
        )

        var tome = try TomeStore.create(title: "My Tome", root: tempRoot, now: now)
        // Add handwritten heading and memo before entries.
        let handwritten = """
        ---
        title: "My Tome"
        created: 2026-12-27
        ---

        ## My Reading Notes

        Keep this paragraph intact.

        """
        try Data(handwritten.utf8).write(to: tome.fileURL, options: .atomic)
        tome = try TomeStore.load(fileURL: tome.fileURL)

        tome = try TomeStore.append(article: a, to: tome)
        tome = try TomeStore.append(article: b, to: tome)
        XCTAssertEqual(tome.entries.count, 2)

        // Reorder b before a.
        tome = try TomeStore.reorder(entries: [tome.entries[1], tome.entries[0]], in: tome)
        XCTAssertEqual(tome.entries.map(\.articleID), ["2222bbbb", "1111aaaa"])

        // Remove a.
        tome = try TomeStore.remove(articleID: "1111aaaa", from: tome)
        XCTAssertEqual(tome.entries.map(\.articleID), ["2222bbbb"])

        // Rename Tome.
        tome = try TomeStore.rename(tome: tome, newTitle: "Renamed Tome")
        XCTAssertEqual(tome.title, "Renamed Tome")

        let finalText = try String(contentsOf: tome.fileURL, encoding: .utf8)
        XCTAssertTrue(finalText.contains("## My Reading Notes"))
        XCTAssertTrue(finalText.contains("Keep this paragraph intact."))
        XCTAssertTrue(finalText.contains("title: \"Renamed Tome\""))
        XCTAssertFalse(finalText.contains("1111aaaa"))
    }

    func testTomeHandlesEscapedBracketsInArticleTitle() throws {
        let now = Date(timeIntervalSince1970: 1_798_358_400)
        let article = try ArticleBundleStore.save(
            metadata: ArticleMetadata(
                id: "9b68c36c",
                title: "Dev Log [10/15] Notes",
                url: "https://example.com/devlog",
                author: [],
                site: "note",
                published: nil,
                saved: now,
                conversion: .ok,
                missing: []
            ),
            body: "# Log",
            root: tempRoot
        )
        var tome = try TomeStore.create(title: "Logs", root: tempRoot, now: now)
        tome = try TomeStore.append(article: article, to: tome)
        tome = try TomeStore.append(article: article, to: tome)

        XCTAssertEqual(tome.entries.count, 1)
        XCTAssertEqual(tome.entries[0].articleID, "9b68c36c")
        XCTAssertEqual(tome.entries[0].title, "Dev Log [10/15] Notes")

        tome = try TomeStore.remove(articleID: "9b68c36c", from: tome)
        XCTAssertTrue(tome.entries.isEmpty)
    }

    func testSameArticleInTwoTomesKeepsSingleBundle() throws {
        let now = Date(timeIntervalSince1970: 1_798_358_400)
        let article = try ArticleBundleStore.save(
            metadata: ArticleMetadata(
                id: "abcd1234",
                title: "Shared",
                url: "https://example.com/shared",
                author: [],
                site: "example.com",
                published: nil,
                saved: now,
                conversion: .ok,
                missing: []
            ),
            body: "# Shared",
            root: tempRoot
        )
        let t1 = try TomeStore.create(title: "Tome One", root: tempRoot, now: now)
        let t2 = try TomeStore.create(title: "Tome Two", root: tempRoot, now: now)
        _ = try TomeStore.append(article: article, to: t1)
        _ = try TomeStore.append(article: article, to: t2)

        XCTAssertEqual(ArticleBundleStore.loadAll(root: tempRoot).count, 1)
    }

    func testMarkdownHTMLRendererSanitizesScriptsAndUnsafeLinks() {
        let meta = ArticleMetadata(
            id: "abcd1234",
            title: "Safety Test",
            url: "https://example.com/safe",
            author: [],
            site: "example.com",
            published: nil,
            saved: Date(),
            conversion: .ok,
            missing: []
        )
        let md = """
        <script>alert('xss')</script>

        [bad](javascript:alert(1))

        <img src=x onerror=alert(1)>

        ![local](./assets/01.png)

        > [!NOTE]
        > Note text

        > Tweet quote
        > https://x.com/user/status/1234567890
        """
        let html = MarkdownHTMLRenderer.renderDocument(metadata: meta, markdown: md)
        XCTAssertFalse(html.contains("<script>alert"))
        XCTAssertTrue(html.contains("&lt;script&gt;alert"))
        XCTAssertFalse(html.contains("href=\"javascript:"))
        XCTAssertFalse(html.contains("<img src=x onerror="))
        XCTAssertTrue(html.contains("engram-asset://abcd1234/01.png"))
        XCTAssertTrue(html.contains("callout-note"))
        XCTAssertTrue(html.contains("tweet-fallback"))
        XCTAssertTrue(html.contains("https://x.com/user/status/1234567890"))
        // Safe <br> inside table cells renders as a real line break while scripts stay escaped.
        let brHTML = MarkdownHTMLRenderer.renderInline("a<br>b<BR />c")
        XCTAssertEqual(brHTML, "a<br>b<br>c")
        let linkHTML = MarkdownHTMLRenderer.renderInline("[https://x.com/shiokara\\_botter](https://x.com/shiokara_botter)")
        XCTAssertEqual(linkHTML, "<a href=\"https://x.com/shiokara_botter\">https://x.com/shiokara_botter</a>")
    }

    func testMarkdownHTMLRendererNormalizesAndWrapsMathForKatex() {
        let meta = ArticleMetadata(
            id: "math1234",
            title: "Math Test",
            url: "https://example.com/math",
            author: [],
            site: "Qiita",
            published: nil,
            saved: Date(),
            conversion: .ok,
            missing: []
        )
        let md = #"""
        Inline $(\\Omega, \\tau\_0)$ formula.

        $$\\begin{aligned}
        L &= a \\  
        &= b
        \\end{aligned}$$

        ```math
        \begin{aligned}
        \Psi(u) &= \phi(u)
        \end{aligned}
        ```
        """#
        let html = MarkdownHTMLRenderer.renderDocument(metadata: meta, markdown: md)
        XCTAssertTrue(html.contains("engram-katex://bundle/katex.min.js"))
        XCTAssertTrue(html.contains("engram-katex://bundle/katex.min.css"))
        XCTAssertTrue(html.contains("engram-math-inline"))
        XCTAssertTrue(html.contains("engram-math-display"))
        XCTAssertTrue(html.contains("\\Omega"))
        XCTAssertTrue(html.contains("\\tau_0"))
        // Keep aligned line break `\\` intact and render ```math as display math rather than <pre>.
        XCTAssertTrue(html.contains("\\\\"))
        XCTAssertFalse(html.contains("\\= b"))
        XCTAssertFalse(html.contains("<span class=\"code-lang\">math</span>"))
        XCTAssertTrue(html.contains("\\Psi(u)"))
        // Defuddle-collapsed `\=` recovers to `\\ &=` in aligned blocks and `=` otherwise.
        let collapsedAligned = MarkdownHTMLRenderer.normalizeTex("\\begin{aligned} a &= b \\= c \\end{aligned}")
        XCTAssertTrue(collapsedAligned.contains("\\\\ &= c"))
        let collapsedPlain = MarkdownHTMLRenderer.normalizeTex("P_A \\= sqrt(2)")
        XCTAssertEqual(collapsedPlain, "P_A = sqrt(2)")
        let escapedStar = MarkdownHTMLRenderer.normalizeTex(#"\\tau^\* = A^\*"#)
        XCTAssertEqual(escapedStar, #"\tau^* = A^*"#)
    }

    func testLatexBracketMathDelimiters() {
        let md = #"""
        Inline \(P_0 = \frac{D_1}{r - g}\) formula.

        \[
        P_0=\frac{EPS_1}{r}
        \]

        \[x^2 + 1\]
        """#
        let html = MarkdownHTMLRenderer.renderBody(md)
        XCTAssertTrue(html.contains("class=\"engram-math-inline\""))
        XCTAssertTrue(html.contains(#"data-tex="P_0 = \frac{D_1}{r - g}""#))
        XCTAssertTrue(html.contains(#"data-tex="P_0=\frac{EPS_1}{r}""#))
        XCTAssertTrue(html.contains(#"data-tex="x^2 + 1""#))
    }

    func testTableRowPreservesEscapedPipes() {
        let row = #"$C_1$ | **Range** | $\|v_s\| < z_{\mathrm{tr}}$"#
        let cells = MarkdownHTMLRenderer.parseTableRow("| " + row + " |")
        XCTAssertEqual(cells.count, 3)
        XCTAssertEqual(cells[0], #"$C_1$"#)
        XCTAssertEqual(cells[1], #"**Range**"#)
        XCTAssertEqual(cells[2], #"$|v_s| < z_{\mathrm{tr}}$"#)
    }

    func testMermaidDetectionAndTwitterEmbedLoader() {
        let meta = ArticleMetadata(
            id: "mrmd1234",
            title: "Diagram Test",
            url: "https://example.com/diagram",
            author: [],
            site: "Zenn",
            published: nil,
            saved: Date(),
            conversion: .ok,
            missing: []
        )
        let md = """
        ```
        flowchart LR
          A --> B
        ```

        ```mermaid
        sequenceDiagram
          Alice->>Bob: Hi
        ```
        """
        let html = MarkdownHTMLRenderer.renderDocument(metadata: meta, markdown: md)
        XCTAssertTrue(html.contains("engram-mermaid://bundle/mermaid.min.js"))
        let count = html.components(separatedBy: "class=\"engram-mermaid\"").count - 1
        XCTAssertEqual(count, 2)
    }

    func testTweetAttributionBlockquoteAndYouTubeEmbed() {
        let meta = ArticleMetadata(
            id: "embd1234",
            title: "Embed Test",
            url: "https://example.com/embed",
            author: [],
            site: "note",
            published: nil,
            saved: Date(),
            conversion: .ok,
            missing: []
        )
        let md = """
        > Tweet body line
        >
        > — Author (@handle) [December 8, 2026](https://x.com/handle/status/2130437995266445642?ref_src=twsrc%5Etfw)

        https://www.youtube.com/watch?v=S37PBC_Cvj4
        """
        let html = MarkdownHTMLRenderer.renderDocument(metadata: meta, markdown: md)
        XCTAssertTrue(html.contains("class=\"tweet-fallback\""))
        XCTAssertTrue(html.contains("class=\"twitter-tweet\""))
        XCTAssertTrue(html.contains("https://x.com/handle/status/2130437995266445642?ref_src=twsrc%5Etfw"))
        XCTAssertTrue(html.contains("platform.twitter.com/widgets.js"))
        XCTAssertTrue(html.contains("https://www.youtube-nocookie.com/embed/S37PBC_Cvj4"))
        XCTAssertTrue(html.contains("referrerpolicy=\"strict-origin-when-cross-origin\""))
        XCTAssertTrue(html.contains("<meta name=\"referrer\" content=\"strict-origin-when-cross-origin\">"))
    }

    func testStandaloneLinkRendersAsLinkCard() {
        let meta = ArticleMetadata(
            id: "card1234",
            title: "Card Test",
            url: "https://example.com/post",
            author: [],
            site: "Zenn",
            published: nil,
            saved: Date(),
            conversion: .ok,
            missing: []
        )
        let md = "[Example Article](https://zenn.dev/kobao/articles/64a72dc0167ca3)"
        let cardInfo = LinkCardInfo(
            url: "https://zenn.dev/kobao/articles/64a72dc0167ca3",
            title: "Example Article",
            description: "Summary line",
            imageFile: "card-abcd1234.png"
        )
        let html = MarkdownHTMLRenderer.renderDocument(
            metadata: meta,
            markdown: md,
            linkCards: [cardInfo.url: cardInfo]
        )
        XCTAssertTrue(html.contains("class=\"link-card\""))
        XCTAssertTrue(html.contains("Example Article"))
        XCTAssertTrue(html.contains("Summary line"))
        XCTAssertTrue(html.contains("engram-asset://card1234/card-abcd1234.png"))
        XCTAssertTrue(html.contains("zenn.dev"))
    }

    @MainActor
    func testReadingStatePersistence() {
        let stateFile = tempRoot.appendingPathComponent("state.json")
        let store = ReadingStateStore(fileURL: stateFile)
        store.setScrollPosition(0.45, for: "a1")
        store.markTomeUsed("tome-1")
        store.setFontSize(18)
        store.saveNow()

        let reloaded = ReadingStateStore(fileURL: stateFile)
        XCTAssertEqual(reloaded.progress(for: "a1").scrollPosition, 0.45, accuracy: 0.001)
        XCTAssertEqual(reloaded.progress(for: "a1").status, .reading)
        XCTAssertEqual(reloaded.state.recentTomeIDs, ["tome-1"])
        XCTAssertEqual(reloaded.state.fontSize, 18)
    }
}
