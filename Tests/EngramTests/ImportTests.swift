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
}
