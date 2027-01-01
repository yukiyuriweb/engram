import Foundation
import XCTest
@testable import Engram

final class ImportTests: XCTestCase {
    func testExtractURLsHandlesMixedLinesAndInvalidLines() {
        let text = """
        https://example.com/a
        Read this: https://example.com/b?id=1&utm_source=x#top.

        not a url
        mailto:foo@example.com
        https://example.com/c
        """
        let result = URLNormalizer.extractURLs(from: text)
        XCTAssertEqual(result.urls.count, 3)
        XCTAssertEqual(result.invalidCount, 2)
        XCTAssertEqual(result.urls[1], "https://example.com/b?id=1&utm_source=x#top")
    }

    func testParseQiitaAdventCalendar() throws {
        let json = """
        {
          "adventCalendars": {
            "tableAdventCalendars": [{
              "name": "Swift",
              "year": 2026,
              "items": [
                {"series": 1, "day": 2, "comment": "Day 2", "url": "https://qiita.com/u/items/2", "isRevealed": true},
                {"series": 1, "day": 1, "comment": "Day 1", "url": "https://zenn.dev/u/articles/1", "isRevealed": true},
                {"series": 1, "day": 3, "comment": "Unpublished", "url": "", "isRevealed": false}
              ]
            }]
          }
        }
        """
        let html = "<html><body><script type=\"application/json\">\(json)</script></body></html>"
        let cal = try AdventCalendarParser.parse(
            html: html,
            sourceURL: URL(string: "https://qiita.com/advent-calendar/2026/swift")!
        )
        XCTAssertEqual(cal.title, "Swift Advent Calendar 2026")
        XCTAssertEqual(cal.entries.count, 2)
        XCTAssertEqual(cal.skippedCount, 1)
        XCTAssertEqual(cal.entries.map(\.day), [1, 2])
    }

    func testParseAdventarCalendar() throws {
        let html = """
        <html><head><title>Sample - Adventar</title></head><body>
        <script>
        window.__DATA__ = {"entries":[{"day":2,"title":"Second","comment":"","url":"https://note.com/a/n/2"},{"day":1,"title":"First","comment":"","url":"https://zenn.dev/a/articles/1"},{"day":3,"title":"","comment":"Empty","url":""}],"other":[]};
        </script></body></html>
        """
        let cal = try AdventCalendarParser.parse(
            html: html,
            sourceURL: URL(string: "https://adventar.org/calendars/10000")!
        )
        XCTAssertEqual(cal.title, "Sample")
        XCTAssertEqual(cal.entries.count, 2)
        XCTAssertEqual(cal.skippedCount, 1)
        XCTAssertEqual(cal.entries.map(\.title), ["First", "Second"])
    }

    func testUnsupportedCalendarSiteThrows() {
        XCTAssertThrowsError(
            try AdventCalendarParser.parse(html: "<html></html>", sourceURL: URL(string: "https://example.com/cal")!)
        ) { error in
            guard case CalendarParseError.unsupportedSite = error else {
                return XCTFail("Expected unsupportedSite error, got \(error)")
            }
        }
    }

    func testParseFrontmatterSupportsLegacyAndMultipleSourceCalendars() {
        let legacy = """
        ---
        title: "Legacy"
        created: 2026-12-01
        source_calendar: "https://qiita.com/advent-calendar/2026/a"
        ---

        # Notes
        """
        let parsedLegacy = TomeStore.parseFrontmatter(legacy, fallbackTitle: "fallback")
        XCTAssertEqual(parsedLegacy.sourceCalendarURLs, ["https://qiita.com/advent-calendar/2026/a"])

        let multi = """
        ---
        title: "Multi"
        created: 2026-12-01
        source_calendar: "https://qiita.com/advent-calendar/2026/a"
        source_calendars:
          - "https://qiita.com/advent-calendar/2026/a"
          - "https://adventar.org/calendars/12345"
        ---

        # Notes
        """
        let parsedMulti = TomeStore.parseFrontmatter(multi, fallbackTitle: "fallback")
        XCTAssertEqual(parsedMulti.title, "Multi")
        XCTAssertEqual(
            parsedMulti.sourceCalendarURLs,
            ["https://qiita.com/advent-calendar/2026/a", "https://adventar.org/calendars/12345"]
        )
    }

    func testAddAndRemoveSourceCalendarsPreservesBodyAndMigratesLegacyKey() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("EngramTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let tomesDir = TomeStore.tomesDirectory(root: tempRoot)
        try FileManager.default.createDirectory(at: tomesDir, withIntermediateDirectories: true)
        let fileURL = tomesDir.appendingPathComponent("test-cal.md")
        let initial = """
        ---
        title: "Botter"
        created: 2026-12-01
        source_calendar: "https://qiita.com/advent-calendar/2026/botter"
        ---

        ## Memo
        Keep this line intact.
        """
        try Data(initial.utf8).write(to: fileURL)

        let loaded = try TomeStore.load(fileURL: fileURL)
        XCTAssertEqual(loaded.sourceCalendarURLs, ["https://qiita.com/advent-calendar/2026/botter"])

        let added = try TomeStore.addSourceCalendar("https://adventar.org/calendars/99999", to: loaded)
        XCTAssertEqual(
            added.sourceCalendarURLs,
            ["https://qiita.com/advent-calendar/2026/botter", "https://adventar.org/calendars/99999"]
        )

        // Duplicate should be ignored.
        let deduped = try TomeStore.addSourceCalendar("https://adventar.org/calendars/99999", to: added)
        XCTAssertEqual(deduped.sourceCalendarURLs.count, 2)

        // Body must remain untouched and legacy key should be migrated.
        let afterAddContent = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertFalse(afterAddContent.contains("\nsource_calendar:"))
        XCTAssertTrue(afterAddContent.contains("source_calendars:"))
        XCTAssertTrue(afterAddContent.contains("## Memo\nKeep this line intact."))

        // Removing all URLs removes the source_calendars block while keeping the body.
        let removedOne = try TomeStore.removeSourceCalendar("https://qiita.com/advent-calendar/2026/botter", from: deduped)
        XCTAssertEqual(removedOne.sourceCalendarURLs, ["https://adventar.org/calendars/99999"])
        let removedAll = try TomeStore.removeSourceCalendar("https://adventar.org/calendars/99999", from: removedOne)
        XCTAssertTrue(removedAll.sourceCalendarURLs.isEmpty)

        let finalContent = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertFalse(finalContent.contains("source_calendars:"))
        XCTAssertTrue(finalContent.contains("## Memo\nKeep this line intact."))
    }

    func testWriteSourceCalendarsPreservesBlankLineAfterInlineArray() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("EngramTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let tomesDir = TomeStore.tomesDirectory(root: tempRoot)
        try FileManager.default.createDirectory(at: tomesDir, withIntermediateDirectories: true)
        let fileURL = tomesDir.appendingPathComponent("inline-cal.md")
        let initial = """
        ---
        title: "Inline"
        source_calendars: ["https://qiita.com/advent-calendar/2026/a"]

        created: 2026-12-01
        ---

        Body line.
        """
        try Data(initial.utf8).write(to: fileURL)

        let loaded = try TomeStore.load(fileURL: fileURL)
        _ = try TomeStore.addSourceCalendar("https://adventar.org/calendars/12345", to: loaded)
        let updated = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(updated.contains("title: \"Inline\"\n\ncreated: 2026-12-01"))
        XCTAssertTrue(updated.contains("source_calendars:\n  - \"https://qiita.com/advent-calendar/2026/a\"\n  - \"https://adventar.org/calendars/12345\""))
        XCTAssertTrue(updated.contains("Body line."))
    }
}
