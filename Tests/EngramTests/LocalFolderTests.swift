import Foundation
import XCTest
@testable import Engram

final class LocalFolderTests: XCTestCase {
    func testScanIgnoresHiddenAndCacheDirectoriesAndExtractsTitles() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory
            .appendingPathComponent("EngramFolderTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        // Frontmatter title
        try """
        ---
        title: "Daily Market Brief"
        ---
        Body text.
        """.write(to: dir.appendingPathComponent("2026-12-28.md"), atomically: true, encoding: .utf8)

        // Nested H1 title
        let sub = dir.appendingPathComponent("analysis/topic", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try """
        # Patent Analysis Report

        Some content.
        """.write(to: sub.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)

        // Ignored directories
        for ignored in [".git", ".ruff_cache", "node_modules"] {
            let ig = dir.appendingPathComponent(ignored, isDirectory: true)
            try fm.createDirectory(at: ig, withIntermediateDirectories: true)
            try "# Should Be Ignored".write(to: ig.appendingPathComponent("ignored.md"), atomically: true, encoding: .utf8)
        }

        let files = LocalFolderScanner.scan(folderURL: dir)
        XCTAssertEqual(files.count, 2)
        XCTAssertEqual(Set(files.map(\.title)), ["Daily Market Brief", "Patent Analysis Report"])
        XCTAssertTrue(files.contains(where: { $0.relativePath == "analysis/topic/report.md" }))

        let daily = try XCTUnwrap(files.first(where: { $0.relativePath == "2026-12-28.md" }))
        let bundle = try XCTUnwrap(LocalFolderScanner.loadArticleBundle(from: daily))
        XCTAssertEqual(bundle.metadata.title, "Daily Market Brief")
        XCTAssertFalse(bundle.body.contains("title:"))
        XCTAssertTrue(bundle.body.contains("Body text."))
    }

    func testRelativeAssetsPreserveAssetsPrefix() {
        let localHTML = MarkdownHTMLRenderer.renderBody(
            "![Chart](assets/2026-12-28/02.svg)",
            articleID: "folder-abc",
            allowRelativeAssets: true
        )
        XCTAssertTrue(localHTML.contains("engram-asset://folder-abc/assets/2026-12-28/02.svg"))

        let savedHTML = MarkdownHTMLRenderer.renderBody(
            "![Chart](assets/photo.png)",
            articleID: "saved-abc",
            allowRelativeAssets: false
        )
        XCTAssertTrue(savedHTML.contains("engram-asset://saved-abc/photo.png"))
    }
}
