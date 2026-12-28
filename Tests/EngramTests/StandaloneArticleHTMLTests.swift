import Foundation
import XCTest
@testable import Engram

final class StandaloneArticleHTMLTests: XCTestCase {
    private var folder: URL!
    private let resourcesURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources", isDirectory: true)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("assets"), withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func article(_ body: String) -> SavedArticleBundle {
        SavedArticleBundle(
            metadata: ArticleMetadata(
                id: "abcd1234", title: "Title", url: "https://example.com/a", author: [], site: nil,
                published: nil, saved: Date(timeIntervalSince1970: 0), conversion: .ok, missing: []
            ),
            body: body,
            folderURL: folder,
            fileURL: folder.appendingPathComponent("index.md"),
            assetsURL: folder.appendingPathComponent("assets", isDirectory: true)
        )
    }

    private func render(_ body: String) -> String {
        StandaloneArticleHTML.render(article: article(body), resourcesURL: resourcesURL)
    }

    func testInlinesImagesAndLeavesNoCustomSchemes() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        try png.write(to: folder.appendingPathComponent("assets/01.png"))
        let html = render("![a](./assets/01.png)\n\n![gone](./assets/02.png)")
        XCTAssertTrue(html.contains("src=\"data:image/png;base64,\(png.base64EncodedString())\""))
        for scheme in ["engram-asset:", "engram-katex:", "engram-mermaid:", "engram-hljs:"] {
            XCTAssertFalse(html.contains(scheme), scheme)
        }
    }

    func testDoesNotInlineFilesOutsideAssets() throws {
        let secret = Data("secret".utf8)
        try secret.write(to: folder.appendingPathComponent("secret.png"))
        for path in ["./assets/../secret.png", "./assets/%2e%2e%2fsecret.png"] {
            XCTAssertFalse(render("![a](\(path))").contains(secret.base64EncodedString()), path)
        }
    }

    func testIncludesOnlyTheLibrariesTheArticleUses() {
        let plain = render("Just text.")
        XCTAssertFalse(plain.contains("<script src=\"data:"))
        XCTAssertLessThan(plain.utf8.count, 50_000)

        let math = render("$$x^2$$")
        XCTAssertEqual(math.components(separatedBy: "<script src=\"data:").count, 2)
        XCTAssertTrue(math.contains("data:font/woff2;base64,"))
        XCTAssertFalse(math.contains("url(fonts/"))

        let mermaid = render("```mermaid\ngraph TD; A-->B\n```")
        XCTAssertEqual(mermaid.components(separatedBy: "<script src=\"data:").count, 2)
        XCTAssertFalse(mermaid.contains("<style media="))

        let code = render("```swift\nlet a = 1\n```")
        XCTAssertEqual(code.components(separatedBy: "<script src=\"data:").count, 2)
        XCTAssertTrue(code.contains("<style media=\"(prefers-color-scheme: dark)\">"))
    }

    func testRevisionChangesWithSite() {
        let original = article("one")
        var renamed = original.metadata
        renamed.site = "Example"
        XCTAssertNotEqual(
            StandaloneArticleHTML.revision(metadata: original.metadata, body: original.body),
            StandaloneArticleHTML.revision(metadata: renamed, body: original.body)
        )
    }

    func testRevisionChangesWithBody() {
        let a = article("one"), b = article("two")
        XCTAssertEqual(
            StandaloneArticleHTML.revision(metadata: a.metadata, body: a.body),
            StandaloneArticleHTML.revision(metadata: a.metadata, body: a.body)
        )
        XCTAssertNotEqual(
            StandaloneArticleHTML.revision(metadata: a.metadata, body: a.body),
            StandaloneArticleHTML.revision(metadata: b.metadata, body: b.body)
        )
    }
}
