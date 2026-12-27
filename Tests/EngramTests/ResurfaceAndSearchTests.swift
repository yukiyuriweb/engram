import Foundation
import XCTest
@testable import Engram

private struct FixedTestRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

final class ResurfaceAndSearchTests: XCTestCase {
    private func makeBundle(
        _ id: String,
        title: String,
        authors: [String] = [],
        body: String = "",
        saved: Date
    ) -> SavedArticleBundle {
        let folder = URL(fileURLWithPath: "/tmp/\(id)")
        return SavedArticleBundle(
            metadata: ArticleMetadata(
                id: id,
                title: title,
                url: "https://example.com/\(id)",
                author: authors,
                site: "example.com",
                published: nil,
                saved: saved,
                conversion: .ok,
                missing: []
            ),
            body: body,
            folderURL: folder,
            fileURL: folder.appendingPathComponent("index.md"),
            assetsURL: folder.appendingPathComponent("assets")
        )
    }

    func testResurfaceEligibilityStabilityAndCycle() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 12))!
        let old = now.addingTimeInterval(-40 * 24 * 60 * 60)
        let recent = now.addingTimeInterval(-10 * 24 * 60 * 60)

        let articles = [
            makeBundle("a", title: "A", saved: old),
            makeBundle("b", title: "B", saved: old),
            makeBundle("c", title: "C", saved: old),
            makeBundle("d", title: "D", saved: old),
            makeBundle("e", title: "E", saved: old),
            makeBundle("new", title: "New", saved: recent),
            makeBundle("done", title: "Done", saved: old),
        ]
        let progress: [String: ArticleProgress] = [
            "done": ArticleProgress(scrollPosition: 1, status: .finished, lastReadAt: now)
        ]

        var rng = FixedTestRNG(seed: 7)
        let week1 = ResurfacePicker.select(from: articles, progress: progress, current: nil, now: now, calendar: calendar, using: &rng)
        XCTAssertEqual(week1.ids.count, 3)
        XCTAssertTrue(Set(week1.ids).isSubset(of: ["a", "b", "c", "d", "e"]))

        var otherRNG = FixedTestRNG(seed: 999)
        let sameWeek = ResurfacePicker.select(from: articles, progress: progress, current: week1, now: now, calendar: calendar, using: &otherRNG)
        XCTAssertEqual(sameWeek.ids, week1.ids)

        let week2Date = calendar.date(byAdding: .day, value: 7, to: now)!
        let week2 = ResurfacePicker.select(from: articles, progress: progress, current: week1, now: week2Date, calendar: calendar, using: &rng)
        XCTAssertEqual(week2.ids.count, 2)
        XCTAssertTrue(Set(week1.ids).isDisjoint(with: Set(week2.ids)))
        XCTAssertEqual(Set(week1.ids).union(week2.ids), ["a", "b", "c", "d", "e"])

        let week3Date = calendar.date(byAdding: .day, value: 14, to: now)!
        let week3 = ResurfacePicker.select(from: articles, progress: progress, current: week2, now: week3Date, calendar: calendar, using: &rng)
        XCTAssertEqual(week3.ids.count, 3)
    }

    @MainActor
    func testSearchMatchesTitleAuthorAndBody() {
        let now = Date()
        let articles = [
            makeBundle("1", title: "Stochastic Volatility", authors: ["Alice"], body: "Heston model", saved: now),
            makeBundle("2", title: "Rust Async", authors: ["Bob"], body: "Tokio runtime", saved: now),
            makeBundle("3", title: "Notes", authors: ["Charlie"], body: "Mentions Kalman filter", saved: now),
        ]

        XCTAssertEqual(EngramStore.filter(articles: articles, query: "volatility").map(\.id), ["1"])
        XCTAssertEqual(EngramStore.filter(articles: articles, query: "bob").map(\.id), ["2"])
        XCTAssertEqual(EngramStore.filter(articles: articles, query: "kalman").map(\.id), ["3"])
        XCTAssertEqual(EngramStore.filter(articles: articles, query: "   ").count, 3)
    }
}
